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

(import :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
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
        +conv-island-three-total-get-count+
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
        island-three-post-requires-tenant-seal?
        island-three-probe-get-allowed?
        island-three-route-class
        verify-converged-manifest-invariants
        mesh-usage-flags-complete?
        structural-zero-digit-hygiene-ok?
        summarize-fingerprint-propagation-savings)

;; Exact 3-island manifest cardinalities (`ADR-0114..0119` x `ADR-0120..0133 + ADR-0135`
;; x `REQ-IDWR-72..92`): 7 microkernel + 23 EMMU + 8 IDWR = 38.
(def +conv-island-one-manifest-count+                7)
(def +conv-island-two-manifest-count+                23)
(def +conv-island-three-manifest-count+              8)
(def +conv-total-manifest-count+                     38)

;; Island-2 exact method+path surface (`18 POST + 6 GET = 24 = 23 + 1 exact+stream`).
(def +conv-island-two-tenant-post-count+             16)
(def +conv-island-two-reaper-post-count+             2)
(def +conv-island-two-exact-post-count+              18)
(def +conv-island-two-exact-get-count+               6)
(def +conv-island-two-sse-stream-count+              5)

;; Island-3 exact method+path surface (`21 POST + 10 GET = 31 live routes`).
;; Prefix-hosted under `/v1/8d/` & `/v1/mesh/`: 20 POST + 5 GET = 25.
;; Top-level exact: 1 POST (`/v1/chat/completions`) + 5 GET probes/models = 6.
(def +conv-island-three-emmu-post-count+             17)
(def +conv-island-three-packstore-tenant-post-count+ 1)
(def +conv-island-three-operator-post-count+         1)
(def +conv-island-three-admin-post-count+            1)
(def +conv-island-three-openai-post-count+           1)
(def +conv-island-three-prefix-post-count+           20)
(def +conv-island-three-total-post-count+            21)
(def +conv-island-three-prefix-get-count+            5)
(def +conv-island-three-probe-get-count+             5)
(def +conv-island-three-total-get-count+             10)
(def +conv-island-three-total-live-routes+           31)

(def +conv-server-hard-loc-ceiling+                  800)
(def +conv-sole-exe-slot-count+                      1)

;; Canonical `kontinuum mesh` flags spanning `REQ-IDWR-86..92`.
(def +conv-mesh-required-cli-flags+
  '("--port"
    "--self-check"
    "--max-seconds"
    "--auto-rehydrate"
    "--checkpoint-on-exit"
    "--checkpoint-interval-sec"
    "--auto-compact-retracted-threshold"
    "--max-clusters-per-tenant"
    "--tenant-policy-file"
    "--audit-log-path"
    "--audit-max-bytes"))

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
  '("/healthz"
    "/readyz"
    "/metrics"
    "/health"
    "/v1/models"))

;; `REQ-IDWR-88` PackStore POST route requiring strict F12 `u32` `tenant_domain`
;; sealing (`Audit F20`: blocks implicit default `1001` fallback).
(def (island-three-packstore-tenant-post-routes)
  '("/v1/8d/packstore/retract-lazy"))

(def (island-three-operator-post-routes)
  '("/v1/8d/packstore/auto-compact"))

(def (island-three-admin-post-routes)
  '("/v1/8d/admin/reload-policy"))

(def (island-three-admin-get-routes)
  '("/v1/8d/admin/audit-tail"
    "/v1/8d/admin/audit-verify"))

(def (island-two-durable-checkpoint-routes)
  '("/v1/emmu/sessions/durable-stream/start"
    "/v1/emmu/sessions/durable-stream/resume"
    "/v1/emmu/sessions/durable-stream/rehydrate"
    "/v1/emmu/sessions/durable-stream/telemetry"))

(def (island-two-graceful-drain-routes)
  '("/v1/emmu/sessions/durable-stream/drain/begin"
    "/v1/emmu/sessions/durable-stream/drain/handoff"
    "/v1/emmu/sessions/durable-stream/drain/admit"
    "/v1/emmu/sessions/durable-stream/drain/telemetry"))

;; Query-aware F12 `u32` tenant seal selector for Island-3 POST paths.
;; Closes `Audit F20` including `?query` suffix smuggling attempts.
(def (island-three-post-requires-tenant-seal? method path)
  (and (string? method)
       (string? path)
       (string=? method "POST")
       (or (%str-prefix? "/v1/8d/emmu/" path)
           (%str-prefix? "/v1/mesh/emmu/" path)
           (string=? path "/v1/8d/packstore/retract-lazy")
           (%str-prefix? "/v1/8d/packstore/retract-lazy?" path))))

;; Exact GET-only probe/metrics/model gate (neutralizes substring matching F21).
(def (island-three-probe-get-allowed? method path)
  (and (string? method)
       (string? path)
       (string=? method "GET")
       (and (member path (island-three-probe-get-routes)) #t)))

;; Canonical single-call role classifier for Island-3 method+path pairs.
(def (island-three-route-class method path)
  (cond
   ((or (not (string? method)) (not (string? path))) 'rejected)
   ((island-three-probe-get-allowed? method path) 'probe-get)
   ((and (string=? method "POST") (string=? path "/v1/chat/completions")) 'openai-post)
   ((and (string=? method "POST") (member path (strict-idwr-emmu-exact-routes))) 'tenant-emmu-post)
   ((and (string=? method "POST") (member path (island-three-packstore-tenant-post-routes))) 'tenant-packstore-post)
   ((and (string=? method "POST") (member path (island-three-operator-post-routes))) 'operator-post)
   ((and (string=? method "POST") (member path (island-three-admin-post-routes))) 'admin-bearer-post)
   ((and (string=? method "GET")  (member path (island-three-admin-get-routes))) 'admin-bearer-get)
   ((and (string=? method "GET")  (member path (strict-island-three-get-routes))) 'telemetry-get)
   (else 'rejected)))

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
         (ok?  (and (hash-get v "disjoint")
                    (= (hash-get v "collision_count") 0)
                    (hash-get v "async_before_micro")
                    (hash-get v "healthz_before_health")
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
                    (= (+ i3p +conv-island-three-openai-post-count+)
                       +conv-island-three-total-post-count+)
                    (= (+ i3g +conv-island-three-probe-get-count+)
                       +conv-island-three-total-get-count+))))
    (hash ("ok" ok?)
          ("disjoint" (hash-get v "disjoint"))
          ("async_before_micro" (hash-get v "async_before_micro"))
          ("healthz_before_health" (hash-get v "healthz_before_health"))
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
          ("island_three_live_total"
           (+ i3p +conv-island-three-openai-post-count+
              i3g +conv-island-three-probe-get-count+)))))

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
