;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Byte-Budget, Live Mach UMA Headroom, Cross-Island Route Seal,
;;; and Zero-Digit Yuanxu Modularity Policy (`ADR-0128`, `REQ-GOV-1..4`).
;;;
;;; Strictly ZERO server imports, ZERO C/Metal/CUDA edits, pure exact-integer
;;; arithmetic matching `HeadBankBudgetGovernanceSafety.lean` and
;;; `head_bank_budget_governance.qnt`.

(import :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy)

(export +budget-bps-denom+
        +budget-default-headroom-bps+
        +budget-min-headroom-bps+
        +budget-max-headroom-bps+
        +budget-default-min-reserve-bytes+
        +budget-default-static-max-bytes+
        +budget-default-fallback-bytes+
        +scratch-act-factor-bytes+
        +scratch-cand-factor-bytes+
        +server-subpackage-descriptors+
        +server-max-module-loc+
        estimate-head-scratch-bytes
        estimate-head-handle-total-bytes
        compute-effective-byte-budget
        plan-multi-lru-byte-eviction
        plan-idle-trim-victims
        byte-budget-conservation-ok?
        strict-island-three-post-routes
        strict-island-three-get-routes
        strict-island-three-route-allowed?
        summarize-emmu-cap-matrix
        filename-has-ascii-digit?
        subpackage-descriptor-complete?
        evaluate-server-modularity-contract)

(def +budget-bps-denom+                  10000)
(def +budget-default-headroom-bps+       2500)
(def +budget-min-headroom-bps+           500)
(def +budget-max-headroom-bps+           8000)
;; 512 MiB host safety floor reserved for OS + Metal command buffers.
(def +budget-default-min-reserve-bytes+  536870912)
;; 128 MiB default resident head-bank static byte cap.
(def +budget-default-static-max-bytes+   134217728)
;; 32 MiB fail-closed cap when live Mach UMA probe fails/unavailable.
(def +budget-default-fallback-bytes+     33554432)

;; Exact mutable C11 scratch footprint per `ADR-0113` head handle:
;;   tail_buf (f32: 4B) + q8_acts (i8: 1B) = 5B * max_reqs * hidden_dim
;;   sparse_out (f32: 4B) + ref_ids (u32: 4B) + ref_scores (f32: 4B) = 12B * max_reqs * max_cands
(def +scratch-act-factor-bytes+          5)
(def +scratch-cand-factor-bytes+         12)

(def +server-subpackage-descriptors+
  '("build.ss" "interface.ss" "objects.ss" "types.ss"))

(def +server-max-module-loc+             800)

(def (%nonneg-exact? x)
  (and (integer? x) (exact? x) (>= x 0)))

;; Pure exact mutable scratch buffer byte estimate for one C11 head handle.
(def (estimate-head-scratch-bytes hidden-dim max-reqs max-cands)
  (if (and (%nonneg-exact? hidden-dim)
           (%nonneg-exact? max-reqs)
           (%nonneg-exact? max-cands))
    (+ (* max-reqs hidden-dim +scratch-act-factor-bytes+)
       (* max-reqs max-cands +scratch-cand-factor-bytes+))
    0))

;; Pure exact total byte estimate (`w_q6k` + mutable scratch buffers).
(def (estimate-head-handle-total-bytes vocab-size hidden-dim max-reqs max-cands)
  (let ((w (estimate-q6k-head-bytes vocab-size hidden-dim))
        (s (estimate-head-scratch-bytes hidden-dim max-reqs max-cands)))
    (+ w s)))

;; Clamp static byte budget against live Mach UMA headroom probe.
;; Fail-closed to `min(static-cap, fallback-cap)` when `probe-ok?` is `#f`,
;; and to `0` when `uma-avail-bytes <= min-reserve-bytes`.
(def (compute-effective-byte-budget static-max-bytes
                                    uma-avail-bytes
                                    headroom-bps
                                    min-reserve-bytes
                                    probe-ok?
                                    fallback-bytes: (fallback-bytes +budget-default-fallback-bytes+))
  (let ((scap (if (%nonneg-exact? static-max-bytes) static-max-bytes 0))
        (fcap (if (%nonneg-exact? fallback-bytes) fallback-bytes 0)))
    (cond
     ((not probe-ok?)
      (min scap fcap))
     ((or (not (%nonneg-exact? uma-avail-bytes))
          (not (%nonneg-exact? min-reserve-bytes))
          (not (%nonneg-exact? headroom-bps)))
      (min scap fcap))
     ((<= uma-avail-bytes min-reserve-bytes)
      0)
     (else
      (let* ((bps (min +budget-max-headroom-bps+
                       (max 0 headroom-bps)))
             (free-above (- uma-avail-bytes min-reserve-bytes))
             (uma-cap (quotient (* free-above bps) +budget-bps-denom+)))
        (min scap uma-cap))))))

;; Insertion-sort idle descriptors `(idx last-used-ms bytes)` by ascending
;; `last-used-ms`, tie-breaking by lowest `idx`.
(def (%sort-idle-lru descs)
  (def (before? a b)
    (let ((ta (cadr a)) (tb (cadr b)))
      (or (< ta tb) (and (= ta tb) (< (car a) (car b))))))
  (def (ins x sorted)
    (if (or (null? sorted) (before? x (car sorted)))
      (cons x sorted)
      (cons (car sorted) (ins x (cdr sorted)))))
  (let lp ((xs descs) (acc '()))
    (if (null? xs) acc (lp (cdr xs) (ins (car xs) acc)))))

;; Deterministic multi-victim LRU byte-budget planner.
;; `slot-descs`: list of `(idx state last-used-ms bytes)` for every slot.
;; Returns `(values status dst-idx victim-indices freed-bytes)`:
;;   - `'ok`                 : evict `victim-indices` (possibly empty), open in `dst-idx`
;;   - `'over-budget-single` : `needed-bytes > effective-budget-bytes` -> HTTP 503
;;   - `'over-budget-active` : `active + opening + needed > effective-budget` -> HTTP 503
;;   - `'all-slots-busy`     : no empty or idle slot exists -> HTTP 503
(def (plan-multi-lru-byte-eviction slot-descs needed-bytes effective-budget-bytes)
  (cond
   ((or (not (%nonneg-exact? needed-bytes)) (<= needed-bytes 0)
        (not (%nonneg-exact? effective-budget-bytes))
        (> needed-bytes effective-budget-bytes))
    (values 'over-budget-single #f '() 0))
   (else
    (let lp ((xs slot-descs)
             (locked-b 0)
             (idle-b 0)
             (first-empty #f)
             (idle-list '()))
      (if (null? xs)
        (cond
         ((> (+ locked-b needed-bytes) effective-budget-bytes)
          (values 'over-budget-active #f '() 0))
         ((and (not first-empty) (null? idle-list))
          (values 'all-slots-busy #f '() 0))
         (else
          (let* ((sorted (%sort-idle-lru idle-list))
                 (total0 (+ locked-b idle-b)))
            (let ev ((cands sorted) (victims '()) (freed 0) (dst first-empty))
              (if (and dst (<= (+ (- total0 freed) needed-bytes) effective-budget-bytes))
                (values 'ok dst (reverse victims) freed)
                (if (null? cands)
                  (values 'over-budget-active #f '() 0)
                  (let* ((v (car cands))
                         (vi (car v))
                         (vb (caddr v)))
                    (ev (cdr cands)
                        (cons vi victims)
                        (+ freed vb)
                        (or dst vi)))))))))
        (let* ((d (car xs))
               (idx (car d))
               (st (cadr d))
               (ts (caddr d))
               (sb (cadddr d)))
          (cond
           ((or (eq? st 'active) (eq? st 'opening))
            (lp (cdr xs) (+ locked-b sb) idle-b first-empty idle-list))
           ((eq? st 'idle)
            (lp (cdr xs) locked-b (+ idle-b sb) first-empty
                (cons (list idx ts sb) idle-list)))
           (else
            (lp (cdr xs) locked-b idle-b (or first-empty idx) idle-list)))))))))

;; Plan oldest idle slot indices to close so committed bytes fit inside `target-bytes`.
;; Active and opening slots are never revoked mid-flight.
;; Returns `(values victim-indices freed-bytes remaining-committed-bytes)`.
(def (plan-idle-trim-victims slot-descs target-bytes)
  (let ((tcap (if (%nonneg-exact? target-bytes) target-bytes 0)))
    (let lp ((xs slot-descs) (locked-b 0) (idle-b 0) (idle-list '()))
      (if (null? xs)
        (let ((total0 (+ locked-b idle-b)))
          (if (<= total0 tcap)
            (values '() 0 total0)
            (let ev ((cands (%sort-idle-lru idle-list)) (victims '()) (freed 0))
              (let ((rem (- total0 freed)))
                (if (or (<= rem tcap) (null? cands))
                  (values (reverse victims) freed rem)
                  (let ((v (car cands)))
                    (ev (cdr cands)
                        (cons (car v) victims)
                        (+ freed (caddr v)))))))))
        (let* ((d (car xs))
               (idx (car d))
               (st (cadr d))
               (ts (caddr d))
               (sb (cadddr d)))
          (cond
           ((or (eq? st 'active) (eq? st 'opening))
            (lp (cdr xs) (+ locked-b sb) idle-b idle-list))
           ((eq? st 'idle)
            (lp (cdr xs) locked-b (+ idle-b sb)
                (cons (list idx ts sb) idle-list)))
           (else
            (lp (cdr xs) locked-b idle-b idle-list))))))))

(def (byte-budget-conservation-ok? active-bytes opening-bytes idle-bytes
                                   effective-budget-bytes peak-bytes
                                   budget-shrank?: (shrank? #f))
  (and (%nonneg-exact? active-bytes)
       (%nonneg-exact? opening-bytes)
       (%nonneg-exact? idle-bytes)
       (%nonneg-exact? effective-budget-bytes)
       (%nonneg-exact? peak-bytes)
       (let ((tot (+ active-bytes opening-bytes idle-bytes)))
         (and (<= tot peak-bytes)
              (or shrank? (<= tot effective-budget-bytes))))))

;; Additional Island-3 prefix-hosted POST routes (`REQ-IDWR-88` & `REQ-IDWR-90`).
;; NOTE: `/v1/8d/packstore/retract-lazy` requires strict F12 `u32` `tenant_domain`
;; sealing inside `microkernel-serving.ss` (closes Audit F20).
(def +island-three-packstore-admin-post-routes+
  '("/v1/8d/packstore/retract-lazy"
    "/v1/8d/packstore/auto-compact"
    "/v1/8d/admin/reload-policy"))

;; Exact 20-route Island-3 prefix-hosted POST allowlist covering `REQ-IDWR-73..92`
;; (12 `/v1/8d/emmu/*` + 5 `/v1/mesh/emmu/*` + 2 `/v1/8d/packstore/*` + 1 `/v1/8d/admin/*`).
(def (strict-island-three-post-routes)
  (append (strict-idwr-emmu-exact-routes)
          +island-three-packstore-admin-post-routes+))

;; Exact 5-route Island-3 prefix-hosted GET allowlist covering `REQ-IDWR-72..92`.
(def +island-three-exact-get-routes+
  '("/v1/8d/telemetry"
    "/v1/8d/diagnostics"
    "/v1/8d/admin/audit-tail"
    "/v1/8d/admin/audit-verify"
    "/v1/mesh/emmu/paged-bank"))

(def (strict-island-three-get-routes)
  +island-three-exact-get-routes+)

(def (%has-pfx? (pfx : :string) (s : :string))
  (let ((pn (string-length pfx)))
    (and (fx>= (string-length s) pn)
         (string=? (substring s 0 pn) pfx))))

;; Method-aware exact Island-3 allowlist neutralizing substring `http-str-find-sub`
;; across `/v1/8d/*`, `/v1/mesh/*`, probes, metrics & OpenAI endpoints
;; (`F13` / `F13-ext..ext4`, `REQ-IDWR-72..92`, `ADR-0135`).
;; Returns `#t` for non-Island-3 paths so Island 1 & Island 2 dispatch unaffected.
(def (strict-island-three-route-allowed? (method : :string) (path : :string))
  (cond
   ((or (%has-pfx? "/v1/8d/" path) (%has-pfx? "/v1/mesh/" path))
    (cond
     ((member path +island-three-exact-get-routes+)
      (string=? method "GET"))
     ((or (member path (strict-idwr-emmu-exact-routes))
          (member path +island-three-packstore-admin-post-routes+))
      (string=? method "POST"))
     (else #f)))
   ((or (string=? path "/healthz")
        (string=? path "/readyz")
        (string=? path "/metrics")
        (string=? path "/health")
        (string=? path "/v1/models"))
    (string=? method "GET"))
   ((string=? path "/v1/chat/completions")
    (string=? method "POST"))
   (else #t)))

;; Summarize fixnum capability flags across `ADR-0113..0116` + live Mach UMA probe.
(def (summarize-emmu-cap-matrix e2e-caps graded-caps ctx-caps uma-ok? uma-avail-mb)
  (let ((e-ok (and (fixnum? e2e-caps) (fx> e2e-caps 0)))
        (g-ok (and (fixnum? graded-caps) (fx= (fxand graded-caps 31) 31)))
        (c-ok (and (fixnum? ctx-caps) (fx> ctx-caps 0)))
        (u-ok (and (boolean? uma-ok?) uma-ok? (%nonneg-exact? uma-avail-mb))))
    (hash ("e2e_wave_caps" (if (fixnum? e2e-caps) e2e-caps 0))
          ("e2e_wave_ready" e-ok)
          ("graded_sparse_caps" (if (fixnum? graded-caps) graded-caps 0))
          ("graded_sparse_ready" g-ok)
          ("ctx_governed_caps" (if (fixnum? ctx-caps) ctx-caps 0))
          ("ctx_governed_ready" c-ok)
          ("uma_probe_ok" u-ok)
          ("uma_avail_mb" (if u-ok uma-avail-mb 0))
          ("all_fixnum_typed" (and (fixnum? e2e-caps) (fixnum? graded-caps) (fixnum? ctx-caps)))
          ("all_ready" (and e-ok g-ok c-ok u-ok)))))

;; Pure zero-digit filename predicate (`REQ-GOV-4`).
(def (filename-has-ascii-digit? (name : :string))
  (let ((n (string-length name)))
    (let lp ((i 0))
      (if (fx>= i n)
        #f
        (let ((c (string-ref name i)))
          (if (and (char>=? c #\0) (char<=? c #\9))
            #t
            (lp (fx+ i 1))))))))

(def (subpackage-descriptor-complete? present-basenames)
  (let lp ((req +server-subpackage-descriptors+))
    (if (null? req)
      #t
      (if (member (car req) present-basenames)
        (lp (cdr req))
        #f))))

(def (evaluate-server-modularity-contract root-ss-count
                                          subpkg-count
                                          incomplete-subpkg-count
                                          digit-filename-count
                                          stale-flat-import-count
                                          max-loc-observed
                                          top-level-bin-exists?: (bin-exists? #f))
  (let ((ok? (and (= root-ss-count 0)
                  (not bin-exists?)
                  (>= subpkg-count 11)
                  (= incomplete-subpkg-count 0)
                  (= digit-filename-count 0)
                  (= stale-flat-import-count 0)
                  (< max-loc-observed +server-max-module-loc+))))
    (hash ("ok" ok?)
          ("root_ss_files" root-ss-count)
          ("top_level_bin_exists" (if bin-exists? #t #f))
          ("subpackage_count" subpkg-count)
          ("incomplete_subpackages" incomplete-subpkg-count)
          ("digit_filenames" digit-filename-count)
          ("stale_flat_imports" stale-flat-import-count)
          ("max_loc_observed" max-loc-observed)
          ("max_loc_limit" +server-max-module-loc+))))
