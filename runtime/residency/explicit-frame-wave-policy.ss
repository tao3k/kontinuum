;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Explicit-Frame Async Wave Suspension, Zero-Capture SRFI
;;; Accounting, Observational Equivalence & Cross-Island Route Convergence
;;; Policy (ADR-0130, REQ-FRAME-1..5).
;;;
;;; Strictly ZERO server imports, ZERO C/Metal/CUDA edits, pure exact-integer
;;; arithmetic matching `ExplicitFrameAsyncWaveSafety.lean`,
;;; `explicit_frame_async_wave.qnt`, and `explicit-frame-async-wave.sysml`.

(import :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy)

(export +valid-async-suspend-modes+
        +frame-pin-detach-threshold-ms+
        +frame-island-one-count+
        +frame-island-two-count+
        +frame-island-three-count+
        +frame-total-manifest-count+
        +frame-island-two-exact-post-count+
        +frame-island-two-tenant-post-count+
        +frame-island-two-reaper-post-count+
        +frame-island-two-exact-get-count+
        valid-async-suspend-mode?
        validate-async-suspend-mode
        compute-frame-pin-mode
        count-async-start-srfi-ops
        count-async-resume-srfi-ops
        count-async-total-srfi-ops
        explicit-frame-conservation-ok?
        async-wave-receipt-equiv?
        strict-island-two-tenant-guarded-post-routes
        strict-island-two-operator-post-routes
        strict-island-two-post-routes
        strict-island-two-get-routes
        strict-island-two-route-allowed?
        summarize-explicit-frame-reduction)

;; Supported two-phase async suspension strategies:
;;   - `'srfi226`:        default SRFI-226 cross-thread `trap-syscall-suspend`
;;   - `'explicit-frame`: opt-in stackless single-use boxed Stage-4 closure
(def +valid-async-suspend-modes+
  '(srfi226 explicit-frame))

;; Mirrors `+trap-pin-detach-threshold-ms+` (`wait_ms > 10 ms` detaches to `'watch-only`).
(def +frame-pin-detach-threshold-ms+       10)

;; Exact 3-island route manifest cardinalities (`ADR-0114..0119` x `ADR-0120..0133 + ADR-0135`
;; x `REQ-IDWR-72..92`): 7 microkernel + 23 EMMU (+4 ADR-0132, +4 ADR-0133) + 8 IDWR = 38.
(def +frame-island-one-count+              7)
(def +frame-island-two-count+              23)
(def +frame-island-three-count+            8)
(def +frame-total-manifest-count+          38)

;; Island-2 exact HTTP method+path surface (Audit F18 explicitly distinguishes
;; the 16 strict u32 tenant-guarded POST routes from the 2 operator reaper POSTs).
(def +frame-island-two-tenant-post-count+  16)
(def +frame-island-two-reaper-post-count+  2)
(def +frame-island-two-exact-post-count+   18)
(def +frame-island-two-exact-get-count+    6)

(def (%exact-int? v)
  (and (integer? v) (exact? v)))

(def (%str-has-prefix? pfx s)
  (let ((pn (string-length pfx))
        (sn (string-length s)))
    (and (>= sn pn)
         (string=? (substring s 0 pn) pfx))))

(def (valid-async-suspend-mode? mode)
  (and (symbol? mode)
       (and (memq mode +valid-async-suspend-modes+) #t)))

(def (validate-async-suspend-mode mode)
  (if (valid-async-suspend-mode? mode)
    (values #t 200 mode)
    (values #f 400 "invalid-async-suspend-mode")))

;; Exact integer pin-detach classifier matching `trap-syscall.ss`.
(def (compute-frame-pin-mode wait-ms)
  (if (and (%exact-int? wait-ms) (> wait-ms +frame-pin-detach-threshold-ms+))
    'watch-only
    'pinned))

;; Async Phase A SRFI-226 continuation capture count:
;;   - `'srfi226`:        1 capture (`emmu/trap-syscall-suspend`)
;;   - `'explicit-frame`: 0 captures (all Phase-A effects are tail-resumptive!)
(def (count-async-start-srfi-ops suspend-mode)
  (if (eq? suspend-mode 'explicit-frame) 0 1))

;; Async Phase B SRFI-226 continuation capture/reinstatement count:
;;   - `('srfi226, 'multishot)`:        1 + (if w>0 then 1+w else 0)
;;   - `('srfi226, 'tail-direct)`:      1
;;   - `('explicit-frame, 'multishot)`: (if w>0 then 1+w else 0)
;;   - `('explicit-frame, 'tail-direct)`: 0 (strictly zero SRFI-226 ops!)
(def (count-async-resume-srfi-ops suspend-mode wf-mode (width : :integer))
  (let ((w (if (> width 0) width 0)))
    (+ (if (eq? suspend-mode 'explicit-frame) 0 1)
       (if (eq? wf-mode 'tail-direct)
         0
         (if (> w 0) (+ 1 w) 0)))))

(def (count-async-total-srfi-ops suspend-mode wf-mode (width : :integer))
  (+ (count-async-start-srfi-ops suspend-mode)
     (count-async-resume-srfi-ops suspend-mode wf-mode width)))

;; Joint two-phase async wave + explicit-frame conservation predicate.
(def (explicit-frame-conservation-ok?
       issued suspended committed aborted expired
       active-pins leaked-k wf-forked wf-disposed
       explicit-issued explicit-settled explicit-leaked-frames)
  (and (%exact-int? issued) (>= issued 0)
       (%exact-int? suspended) (>= suspended 0)
       (%exact-int? committed) (>= committed 0)
       (%exact-int? aborted) (>= aborted 0)
       (%exact-int? expired) (>= expired 0)
       (%exact-int? active-pins) (>= active-pins 0)
       (%exact-int? leaked-k) (= leaked-k 0)
       (%exact-int? wf-forked) (>= wf-forked 0)
       (%exact-int? wf-disposed) (= wf-forked wf-disposed)
       (%exact-int? explicit-issued) (>= explicit-issued 0)
       (%exact-int? explicit-settled) (>= explicit-settled 0)
       (%exact-int? explicit-leaked-frames) (= explicit-leaked-frames 0)
       (= issued (+ suspended committed aborted expired))
       (<= active-pins suspended)
       (<= explicit-issued issued)
       (<= explicit-settled explicit-issued)
       (<= (- explicit-issued explicit-settled) suspended)))

;; Observational equivalence comparing `'srfi226` vs `'explicit-frame` resume receipts.
(def (async-wave-receipt-equiv? rec-a rec-b)
  (and (hash-table? rec-a)
       (hash-table? rec-b)
       (equal? (hash-get rec-a "ok") (hash-get rec-b "ok"))
       (equal? (hash-get rec-a "status") (hash-get rec-b "status"))
       (equal? (hash-get rec-a "state") (hash-get rec-b "state"))
       (equal? (hash-get rec-a "state_committed") (hash-get rec-b "state_committed"))
       (equal? (hash-get rec-a "reattached_pin") (hash-get rec-b "reattached_pin"))
       (equal? (hash-get rec-a "s_seal_hex") (hash-get rec-b "s_seal_hex"))
       (wavefront-winner-equiv? (hash-get rec-a "wavefront")
                                (hash-get rec-b "wavefront"))))

;; Exact Island-2 POST routes protected by strict F12 u32 `tenant_domain` seal (16).
(def (strict-island-two-tenant-guarded-post-routes)
  '("/v1/emmu/unified-wave"
    "/v1/emmu/unified-wave/stream"
    "/v1/emmu/sessions/wave"
    "/v1/emmu/sessions/governed-wave"
    "/v1/emmu/sessions/firewall"
    "/v1/emmu/sessions/escape-residency-wave"
    "/v1/emmu/sessions/resumable-wave/resume/stream"
    "/v1/emmu/sessions/resumable-wave/resume"
    "/v1/emmu/sessions/resumable-wave/stream"
    "/v1/emmu/sessions/resumable-wave"
    "/v1/emmu/sessions/durable-stream/start"
    "/v1/emmu/sessions/durable-stream/resume"
    "/v1/emmu/sessions/durable-stream/rehydrate"
    "/v1/emmu/sessions/durable-stream/drain/begin"
    "/v1/emmu/sessions/durable-stream/drain/handoff"
    "/v1/emmu/sessions/durable-stream/drain/admit"))

;; Host-level operator reaper POST routes (2; Audit F18 notes no per-tenant seal).
(def (strict-island-two-operator-post-routes)
  '("/v1/emmu/sessions/silicon-bank/reap"
    "/v1/emmu/sessions/streaming-fabric/reap"))

(def (strict-island-two-post-routes)
  (append (strict-island-two-tenant-guarded-post-routes)
          (strict-island-two-operator-post-routes)))

;; Exact Island-2 GET routes (6; `/v1/emmu/sessions/telemetry` also accepts `?query`).
(def (strict-island-two-get-routes)
  '("/v1/emmu/host/uma-headroom"
    "/v1/emmu/sessions/telemetry"
    "/v1/emmu/sessions/silicon-bank/telemetry"
    "/v1/emmu/sessions/streaming-fabric/telemetry"
    "/v1/emmu/sessions/durable-stream/telemetry"
    "/v1/emmu/sessions/durable-stream/drain/telemetry"))

;; Method-aware exact Island-2 route allowlist (rejects suffix/prefix smuggling).
(def (strict-island-two-route-allowed? method path)
  (and (string? method)
       (string? path)
       (cond
        ((string=? method "POST")
         (and (member path (strict-island-two-post-routes)) #t))
        ((string=? method "GET")
         (or (and (member path (strict-island-two-get-routes)) #t)
             (%str-has-prefix? "/v1/emmu/sessions/telemetry?" path)))
        (else #f))))

(def (summarize-explicit-frame-reduction spec-admitted? (width : :integer) suspend-mode wf-mode)
  (let* ((leg-start (count-legacy-async-start-captures spec-admitted?))
         (leg-res   (count-legacy-async-resume-captures width))
         (leg-tot   (+ leg-start leg-res))
         (srf-start (count-async-start-srfi-ops 'srfi226))
         (srf-res   (count-async-resume-srfi-ops 'srfi226 wf-mode width))
         (cur-start (count-async-start-srfi-ops suspend-mode))
         (cur-res   (count-async-resume-srfi-ops suspend-mode wf-mode width))
         (cur-tot   (+ cur-start cur-res)))
    (hash ("suspend_mode" (if (symbol? suspend-mode) (symbol->string suspend-mode) "unknown"))
          ("wavefront_dispatch" (if (symbol? wf-mode) (symbol->string wf-mode) "unknown"))
          ("legacy_total_ops" leg-tot)
          ("srfi_total_ops" (+ srf-start srf-res))
          ("current_start_ops" cur-start)
          ("current_resume_ops" cur-res)
          ("current_total_ops" cur-tot)
          ("saved_vs_legacy_ops" (- leg-tot cur-tot))
          ("saved_vs_srfi_ops" (- (+ srf-start srf-res) cur-tot))
          ("zero_srfi_ops" (= cur-tot 0)))))
