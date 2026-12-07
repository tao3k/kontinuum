;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Runtime Policy Module for ADR-0126 (`REQ-SERV-1..5`):
;;;   - `REQ-SERV-1`: Fail-closed 64-bit-safe `u32` tenant seal (`[1, 2^32 - 1]`,
;;;     zero fail-open default fallback, rejects `2^32` / `2^32 + 42` with `403`).
;;;   - `REQ-SERV-2`: Dominant UMA inline-vs-async `Q6_K` head dispatch governor
;;;     (`ADR-0114`) + bounded `<= 1` round surgical CEGAR escalation composed with
;;;     `REQ-EMMU-80..81` active-shared FFN & context-ceiling bounds.
;;;   - `REQ-SERV-3`: Native EMMU Cache & closed-loop feedback admission gate
;;;     (`REQ-IDWR-73..74`, dual-model `42.66 GiB` CBF envelope).
;;;   - `REQ-SERV-5`: Machine-verifiable 3-island HTTP/SSE route-prefix disjointness
;;;     manifest across microkernel, `ADR-0114` EMMU, and `REQ-IDWR-72..74` OpenAI.
;;;
;;; Strictly Plane-2 pure: `RUNTIME_IMPORTS_SERVER=0`, zero legacy `F7*` imports.

(import :tao3k/kontinuum/runtime/residency/microkernel-cogov-async-policy)

(export +serving-u32-tenant-min+
        +serving-u32-tenant-max+
        +serving-default-spawn-overhead-us+
        +serving-ctx-min-avail-mib+
        +serving-ctx-max-span-tokens+
        +serving-ctx-min-retention-bps+
        +serving-ctx-min-router-mass-bps+
        +serving-active-tile-tokens+
        +serving-dual-model-gib-x100+
        +serving-cbf-max-phys-mb+
        +serving-cbf-max-mtl-mb+
        +serving-min-darwin-headroom-mb+
        valid-u32-tenant-domain?
        validate-u32-tenant-domain
        authorize-u32-tenant-match
        tenant-pair-distinct-u32?
        select-uma-head-dispatch-plan
        plan-surgical-cegar-round
        evaluate-ctx-ceiling-governor
        plan-unified-serving-head-dispatch
        evaluate-emmu-cache-feedback-gate
        serving-route-manifest
        verify-route-islands-disjoint
        probe-serving-plane-caps)

;;; =========================================================================
;;; Constants (Single-Source Mirrors of ADR-0114, REQ-EMMU-80..81, IDWR-72..74)
;;; =========================================================================

(def +serving-u32-tenant-min+          1)
(def +serving-u32-tenant-max+          4294967295) ;; 2^32 - 1 (`#xFFFFFFFF`)
(def +serving-default-spawn-overhead-us+ 1500)
(def +serving-ctx-min-avail-mib+       2048)
(def +serving-ctx-max-span-tokens+     262144)
(def +serving-ctx-min-retention-bps+   2500)
(def +serving-ctx-min-router-mass-bps+ 5000)
(def +serving-active-tile-tokens+      64)
(def +serving-dual-model-gib-x100+     4266)       ;; 42.66 GiB (Qwen4 + Gemma4)
(def +serving-cbf-max-phys-mb+         512)
(def +serving-cbf-max-mtl-mb+          512)
(def +serving-min-darwin-headroom-mb+  4096)

(def (%exact-int? v)
  (and (integer? v) (exact? v)))

(def (%str-has-prefix? pfx s)
  (let ((pn (string-length pfx))
        (sn (string-length s)))
    (and (>= sn pn)
         (string=? (substring s 0 pn) pfx))))

;;; =========================================================================
;;; 1. Fail-Closed 64-Bit-Safe `u32` Tenant Seal (`REQ-SERV-1`, Audit `F12`)
;;; =========================================================================

;; True strictly iff `d` is an exact integer in `[1, 2^32 - 1]`.
;; Never falls back to a default tenant (e.g. `1001`) and rejects high-word
;; 61-bit fixnums / bignums (`2^32`, `2^32 + 42`) before any C11 `uint32_t` cast.
(def (valid-u32-tenant-domain? d)
  (and (%exact-int? d)
       (>= d +serving-u32-tenant-min+)
       (<= d +serving-u32-tenant-max+)))

(def (validate-u32-tenant-domain d)
  (cond
   ((not (%exact-int? d))
    (values #f 403 "tenant-domain-not-exact-integer"))
   ((= d 0)
    (values #f 403 "tenant-domain-zero-forbidden"))
   ((< d 0)
    (values #f 403 "tenant-domain-negative-forbidden"))
   ((> d +serving-u32-tenant-max+)
    (values #f 403 "tenant-u32-highword-overflow"))
   (else
    (values #t 200 "ok"))))

(def (authorize-u32-tenant-match owner-domain req-domain)
  (let-values (((ook? oc omsg) (validate-u32-tenant-domain owner-domain)))
    (if (not ook?)
      (values #f oc (string-append "owner-" omsg))
      (let-values (((rok? rc rmsg) (validate-u32-tenant-domain req-domain)))
        (cond
         ((not rok?) (values #f rc rmsg))
         ((not (= owner-domain req-domain))
          (values #f 403 "tenant-domain-mismatch"))
         (else (values #t 200 "ok")))))))

;; Proves two tenant domains are both valid `u32` seals and remain distinct mod 2^32.
(def (tenant-pair-distinct-u32? a b)
  (and (valid-u32-tenant-domain? a)
       (valid-u32-tenant-domain? b)
       (not (= (bitwise-and a #xFFFFFFFF)
               (bitwise-and b #xFFFFFFFF)))))

;;; =========================================================================
;;; 2. Dominant UMA Head Governor & Context-Ceiling (`REQ-SERV-2`)
;;; =========================================================================

;; Pure-integer mirror of `kont_asg_select_head_dispatch_mode` (`ADR-0114`):
;;   - `inline_cost_us = gpu_wave_us + est_lmhead_us`
;;   - `async_cost_us  = max(gpu_wave_us, est_lmhead_us) + spawn_overhead_us`
;;   - `audit_exact?` locks `inline`; nominal picks `async-overlap` iff strictly cheaper.
(def (select-uma-head-dispatch-plan gpu-wave-us est-lmhead-us
                                    spawn-overhead-us: (spawn-us +serving-default-spawn-overhead-us+)
                                    audit-exact?: (audit-exact? #f))
  (cond
   ((or (not (%exact-int? gpu-wave-us)) (<= gpu-wave-us 0)
        (not (%exact-int? est-lmhead-us)) (< est-lmhead-us 0)
        (not (%exact-int? spawn-us)) (< spawn-us 0))
    (values #f 400 "invalid-uma-head-timing-params"))
   (else
    (let* ((inline-us (+ gpu-wave-us est-lmhead-us))
           (max-stage (if (>= gpu-wave-us est-lmhead-us) gpu-wave-us est-lmhead-us))
           (async-us  (+ max-stage spawn-us))
           (ae?       (if audit-exact? #t #f))
           (pick-asy? (and (not ae?) (< async-us inline-us)))
           (mode      (if pick-asy? "async-overlap" "inline"))
           (chosen-us (if pick-asy? async-us inline-us))
           (min-cost  (if (<= inline-us async-us) inline-us async-us)))
      (values #t 200
              (hash ("dispatch_mode" mode)
                    ("gpu_wave_us" gpu-wave-us)
                    ("est_lmhead_us" est-lmhead-us)
                    ("spawn_overhead_us" spawn-us)
                    ("inline_cost_us" inline-us)
                    ("async_cost_us" async-us)
                    ("chosen_cost_us" chosen-us)
                    ("saved_vs_inline_us" (- inline-us chosen-us))
                    ("dominates_both" (or ae? (<= chosen-us min-cost)))
                    ("audit_exact" ae?)))))))

;; Pure-integer mirror of `kont_asg_plan_cegar_escalation` (`ADR-0114`):
;;   - Terminates in `<= 1` surgical Q4_K round with `eff_dirty + eff_clean == n_reqs`.
(def (plan-surgical-cegar-round n-reqs dirty-count
                                audit-exact?: (audit-exact? #f))
  (cond
   ((or (not (%exact-int? n-reqs)) (<= n-reqs 0) (> n-reqs 256)
        (not (%exact-int? dirty-count)) (< dirty-count 0) (> dirty-count n-reqs))
    (values #f 400 "invalid-cegar-request-counts"))
   (else
    (let* ((ae?       (if audit-exact? #t #f))
           (eff-dirty (if ae? n-reqs dirty-count))
           (eff-clean (- n-reqs eff-dirty))
           (rounds    (if (> eff-dirty 0) 1 0))
           (q4k-lock? (> eff-dirty 0)))
      (values #t 200
              (hash ("n_reqs" n-reqs)
                    ("surgical_rounds" rounds)
                    ("eff_dirty_count" eff-dirty)
                    ("eff_clean_frozen" eff-clean)
                    ("require_q4k_lock" q4k-lock?)
                    ("conserved" (= (+ eff-dirty eff-clean) n-reqs))
                    ("audit_exact" ae?)))))))

;; Pure-integer mirror of `REQ-EMMU-80..81` active-shared & context-ceiling governor.
(def (evaluate-ctx-ceiling-governor ctx-tokens live-avail-mib
                                    retention-bps: (ret-bps 10000)
                                    router-mass-bps: (mass-bps 10000)
                                    os-pressure-level: (plvl 0))
  (cond
   ((or (not (%exact-int? ctx-tokens)) (<= ctx-tokens 0)
        (not (%exact-int? live-avail-mib)) (< live-avail-mib 0)
        (not (%exact-int? ret-bps)) (< ret-bps 0) (> ret-bps 10000)
        (not (%exact-int? mass-bps)) (< mass-bps 0) (> mass-bps 10000)
        (not (%exact-int? plvl)) (< plvl 0))
    (values #f 400 "invalid-ctx-governor-params"))
   ((> ctx-tokens +serving-ctx-max-span-tokens+)
    (values #f 422 "ctx-tokens-exceeds-262144-ceiling"))
   ((or (< live-avail-mib +serving-ctx-min-avail-mib+) (>= plvl 3))
    (values #f 429 "ctx-governor-memory-or-pressure-denied"))
   ((or (< ret-bps +serving-ctx-min-retention-bps+)
        (< mass-bps +serving-ctx-min-router-mass-bps+))
    (values #f 422 "ctx-governor-retention-or-mass-below-floor"))
   (else
    (let ((active-tiles (quotient (+ ctx-tokens (- +serving-active-tile-tokens+ 1))
                                  +serving-active-tile-tokens+)))
      (values #t 200
              (hash ("admitted" #t)
                    ("ctx_tokens" ctx-tokens)
                    ("active_tiles_64" active-tiles)
                    ("live_avail_mib" live-avail-mib)
                    ("retention_bps" ret-bps)
                    ("router_mass_bps" mass-bps)
                    ("os_pressure_level" plvl)))))))

;; Unified serving head plan composing `REQ-SERV-1` + `ADR-0114` + `REQ-EMMU-80..81`.
(def (plan-unified-serving-head-dispatch
       tenant-domain
       gpu-wave-us: (gpu-us 3910)
       est-lmhead-us: (lmh-us 150)
       spawn-overhead-us: (spawn-us +serving-default-spawn-overhead-us+)
       n-reqs: (n-reqs 32)
       dirty-count: (dirty 0)
       ctx-tokens: (ctx-toks 4096)
       live-avail-mib: (avail-mb 8192)
       retention-bps: (ret-bps 9000)
       router-mass-bps: (mass-bps 9000)
       os-pressure-level: (plvl 0)
       audit-exact?: (audit-exact? #f))
  (let-values (((tok? tc tmsg) (validate-u32-tenant-domain tenant-domain)))
    (if (not tok?)
      (values #f tc tmsg)
      (let-values (((dok? dc dplan)
                    (select-uma-head-dispatch-plan
                      gpu-us lmh-us spawn-overhead-us: spawn-us audit-exact?: audit-exact?)))
        (if (not dok?)
          (values #f dc dplan)
          (let-values (((cok? cc cplan)
                        (plan-surgical-cegar-round n-reqs dirty audit-exact?: audit-exact?)))
            (if (not cok?)
              (values #f cc cplan)
              (let-values (((xok? xc xplan)
                            (evaluate-ctx-ceiling-governor
                              ctx-toks avail-mb
                              retention-bps: ret-bps
                              router-mass-bps: mass-bps
                              os-pressure-level: plvl)))
                (if (not xok?)
                  (values #f xc xplan)
                  (values #t 200
                          (hash ("tenant_domain" tenant-domain)
                                ("head_dispatch" dplan)
                                ("cegar_plan" cplan)
                                ("ctx_governor" xplan)
                                ("dispatch_mode" (hash-get dplan "dispatch_mode"))
                                ("chosen_cost_us" (hash-get dplan "chosen_cost_us"))
                                ("surgical_rounds" (hash-get cplan "surgical_rounds"))
                                ("audit_exact" (if audit-exact? #t #f)))))))))))))

;;; =========================================================================
;;; 3. Native EMMU Cache & Feedback Gate (`REQ-SERV-3`, `REQ-IDWR-73..74`)
;;; =========================================================================

(def (evaluate-emmu-cache-feedback-gate
       owner-tenant req-tenant
       native-only?: (native-only? #t)
       planes-disjoint?: (planes-disjoint? #t)
       pack-restore-syscalls: (pack-sys 0)
       rollback-restore-syscalls: (rb-sys 0)
       model-reload-count: (reloads 0)
       aux-router-ram-mb: (aux-mb 0)
       peak-phys-mb: (phys-mb 320)
       peak-mtl-mb: (mtl-mb 280)
       darwin-headroom-mb: (darwin-mb 8192)
       pack-retracted-after: (retracted 0)
       total-nan-inf: (nan-inf 0))
  (let-values (((aok? ac amsg) (authorize-u32-tenant-match owner-tenant req-tenant)))
    (cond
     ((not aok?) (values #f ac amsg))
     ((or (not (%exact-int? pack-sys)) (not (%exact-int? rb-sys))
          (not (%exact-int? reloads)) (not (%exact-int? aux-mb))
          (not (%exact-int? phys-mb)) (not (%exact-int? mtl-mb))
          (not (%exact-int? darwin-mb)) (not (%exact-int? retracted))
          (not (%exact-int? nan-inf)))
      (values #f 400 "invalid-emmu-cache-gate-metrics"))
     ((or (not native-only?) (not planes-disjoint?))
      (values #f 422 "emmu-cache-must-be-native-and-plane-disjoint"))
     ((or (not (= pack-sys 0)) (not (= rb-sys 0)) (not (= reloads 0)))
      (values #f 422 "nonzero-restore-syscall-or-model-reload"))
     ((or (not (= aux-mb 0)) (not (= retracted 0)) (not (= nan-inf 0)))
      (values #f 422 "nonzero-aux-ram-tombstone-or-nan"))
     ((or (<= phys-mb 0) (> phys-mb +serving-cbf-max-phys-mb+)
          (<= mtl-mb 0) (> mtl-mb +serving-cbf-max-mtl-mb+)
          (< darwin-mb +serving-min-darwin-headroom-mb+))
      (values #f 429 "cbf-memory-envelope-or-darwin-headroom-denied"))
     (else
      (values #t 200
              (hash ("admitted" #t)
                    ("tenant_domain" owner-tenant)
                    ("dual_model_gib_x100" +serving-dual-model-gib-x100+)
                    ("native_only" #t)
                    ("planes_disjoint" #t)
                    ("pack_restore_syscalls" 0)
                    ("rollback_restore_syscalls" 0)
                    ("model_reload_count" 0)
                    ("peak_phys_mb" phys-mb)
                    ("peak_mtl_mb" mtl-mb)
                    ("darwin_headroom_mb" darwin-mb)))))))

;;; =========================================================================
;;; 4. 3-Island Route Disjointness Manifest & Extended Caps (`REQ-SERV-5`)
;;; =========================================================================

;; Each entry is `(island prefix-or-exact kind adr-ref)`.
;; Order inside `microkernel` explicitly places `/v1/microkernel/async/` BEFORE `/v1/microkernel/`.
(def (serving-route-manifest)
  (list
    ;; Island 1: Epistemic Microkernel (`ADR-0120..0126`)
    (hash ("island" "microkernel") ("prefix" "/v1/serving/")            ("match" "prefix") ("adr" "ADR-0126"))
    (hash ("island" "microkernel") ("prefix" "/v1/microkernel/async/")  ("match" "prefix") ("adr" "ADR-0125"))
    (hash ("island" "microkernel") ("prefix" "/v1/microkernel/")        ("match" "prefix") ("adr" "ADR-0124"))
    (hash ("island" "microkernel") ("prefix" "/v1/cartridges/")         ("match" "prefix") ("adr" "ADR-0120"))
    (hash ("island" "microkernel") ("prefix" "/v1/wavefront/")          ("match" "prefix") ("adr" "ADR-0121"))
    (hash ("island" "microkernel") ("prefix" "/v1/traps/")              ("match" "prefix") ("adr" "ADR-0122"))
    (hash ("island" "microkernel") ("prefix" "/v1/lookahead/")          ("match" "prefix") ("adr" "ADR-0123"))
    ;; Island 2: Whole-Layer Adaptive EMMU Serving (`ADR-0114..0119`, `ADR-0132..0133`)
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/unified-wave")                             ("match" "exact+stream") ("adr" "ADR-0114"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/host/uma-headroom")                        ("match" "exact")        ("adr" "ADR-0116"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/telemetry")                       ("match" "exact+query")  ("adr" "ADR-0115"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/wave")                            ("match" "exact")        ("adr" "ADR-0115"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/governed-wave")                   ("match" "exact")        ("adr" "ADR-0116"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/firewall")                        ("match" "exact")        ("adr" "ADR-0117"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/escape-residency-wave")           ("match" "exact")        ("adr" "ADR-0117"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/resumable-wave/resume/stream")    ("match" "exact")        ("adr" "ADR-0119"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/resumable-wave/resume")           ("match" "exact")        ("adr" "ADR-0118"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/resumable-wave/stream")           ("match" "exact")        ("adr" "ADR-0119"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/resumable-wave")                  ("match" "exact")        ("adr" "ADR-0118"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/silicon-bank/reap")               ("match" "exact")        ("adr" "ADR-0118"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/silicon-bank/telemetry")          ("match" "exact")        ("adr" "ADR-0118"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/streaming-fabric/reap")           ("match" "exact")        ("adr" "ADR-0119"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/streaming-fabric/telemetry")      ("match" "exact")        ("adr" "ADR-0119"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/drain/begin")      ("match" "exact")        ("adr" "ADR-0133"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/drain/handoff")    ("match" "exact")        ("adr" "ADR-0133"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/drain/admit")      ("match" "exact")        ("adr" "ADR-0133"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/drain/telemetry")  ("match" "exact")        ("adr" "ADR-0133"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/start")            ("match" "exact")        ("adr" "ADR-0132"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/resume")           ("match" "exact")        ("adr" "ADR-0132"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/rehydrate")        ("match" "exact")        ("adr" "ADR-0132"))
    (hash ("island" "emmu")        ("prefix" "/v1/emmu/sessions/durable-stream/telemetry")        ("match" "exact")        ("adr" "ADR-0132"))
    ;; Island 3: Dual-Model 42.66 GiB Mesh / OpenAI Gateway (`REQ-IDWR-72..92`)
    ;; Order explicitly places `/healthz` BEFORE `/health`.
    (hash ("island" "idwr")        ("prefix" "/healthz")                                          ("match" "exact")        ("adr" "REQ-IDWR-88"))
    (hash ("island" "idwr")        ("prefix" "/readyz")                                           ("match" "exact")        ("adr" "REQ-IDWR-88"))
    (hash ("island" "idwr")        ("prefix" "/metrics")                                          ("match" "exact")        ("adr" "REQ-IDWR-89"))
    (hash ("island" "idwr")        ("prefix" "/health")                                           ("match" "exact")        ("adr" "REQ-IDWR-72"))
    (hash ("island" "idwr")        ("prefix" "/v1/models")                                        ("match" "exact")        ("adr" "REQ-IDWR-72"))
    (hash ("island" "idwr")        ("prefix" "/v1/8d/")                                           ("match" "prefix")       ("adr" "REQ-IDWR-72..92"))
    (hash ("island" "idwr")        ("prefix" "/v1/mesh/")                                         ("match" "prefix")       ("adr" "REQ-IDWR-79..87"))
    (hash ("island" "idwr")        ("prefix" "/v1/chat/completions")                              ("match" "exact")        ("adr" "REQ-IDWR-72"))))

(def (%prefixes-overlap? a b)
  (or (%str-has-prefix? a b)
      (%str-has-prefix? b a)))

(def (verify-route-islands-disjoint (manifest (serving-route-manifest)))
  (let ((collisions '())
        (async-idx #f)
        (micro-idx #f)
        (healthz-idx #f)
        (health-idx #f))
    (let lp-i ((xs manifest) (i 0))
      (when (pair? xs)
        (let* ((e1  (car xs))
               (p1  (hash-get e1 "prefix"))
               (is1 (hash-get e1 "island")))
          (when (string=? p1 "/v1/microkernel/async/") (set! async-idx i))
          (when (string=? p1 "/v1/microkernel/")       (set! micro-idx i))
          (when (string=? p1 "/healthz")               (set! healthz-idx i))
          (when (string=? p1 "/health")                (set! health-idx i))
          (let lp-j ((ys (cdr xs)))
            (when (pair? ys)
              (let* ((e2  (car ys))
                     (p2  (hash-get e2 "prefix"))
                     (is2 (hash-get e2 "island")))
                (when (and (not (string=? is1 is2))
                           (%prefixes-overlap? p1 p2))
                  (set! collisions
                    (cons (hash ("a_island" is1) ("a_prefix" p1)
                                ("b_island" is2) ("b_prefix" p2))
                          collisions))))
              (lp-j (cdr ys)))))
        (lp-i (cdr xs) (+ i 1))))
    (let ((ord-ok? (and async-idx micro-idx (< async-idx micro-idx)))
          (hz-ok?  (and healthz-idx health-idx (< healthz-idx health-idx))))
      (hash ("disjoint" (null? collisions))
            ("collision_count" (length collisions))
            ("collisions" (reverse collisions))
            ("async_before_micro" ord-ok?)
            ("healthz_before_health" hz-ok?)
            ("island_count" 3)
            ("entry_count" (length manifest))))))

(def (probe-serving-plane-caps)
  (let ((base (probe-all-upstream-emmu-caps)))
    (hash ("upstream_emmu_caps" base)
          ("u32_tenant_guard_active" #t)
          ("u32_tenant_max" +serving-u32-tenant-max+)
          ("default_tenant_fallback_disabled" #t)
          ("adr0114_default_spawn_overhead_us" +serving-default-spawn-overhead-us+)
          ("req_emmu_80_81_max_span_tokens" +serving-ctx-max-span-tokens+)
          ("req_emmu_80_81_min_avail_mib" +serving-ctx-min-avail-mib+)
          ("req_idwr_72_74_dual_model_gib_x100" +serving-dual-model-gib-x100+)
          ("route_islands" (verify-route-islands-disjoint)))))
