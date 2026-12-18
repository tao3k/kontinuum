;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigCoupled
;;;
;;; Cross-domain coupled obligations (`models x serving x headroom x concurrency`),
;;; deterministic canonical SHA-256 content-addressed bundle digests, reproducible
;;; multi-domain snapshot export, live `doctor` diagnostics, and POO workload
;;; preset catalog projection.
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .@ .ref .slot? .has? object?)
        (only-in :tao3k/kontinuum/std/ops/hash-ops sha256)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile
                 model-profile-expert-residency-profile)
        :tao3k/kontinuum/profiles/config/presets
        "dynamic-config-codec.ss"
        "dynamic-config-state.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists? host-storage-path-expand))

(export
  dc-canonical-json-string
  dc-compute-bundle-digest-from-protos
  dynamic-config-bundle-digest
  dc-evaluate-cross-domain-obligations
  dynamic-config-doctor-hash
  dynamic-config-bundle-export-hash
  dynamic-config-presets-catalog-hash)

(def (%dcc-sort xs less?)
  (let insert-all ((rest xs) (sorted '()))
    (if (null? rest)
      sorted
      (let ((x (car rest)))
        (insert-all
          (cdr rest)
          (let ins ((ys sorted))
            (cond
             ((null? ys) (list x))
             ((less? x (car ys)) (cons x ys))
             (else (cons (car ys) (ins (cdr ys)))))))))))

;; Deterministic key-sorted JSON serializer so SHA-256 `bundle_digest` is
;; strictly invariant under hash-table bucket ordering.
(def (dc-canonical-json-string val)
  (call-with-output-string
    (lambda (p)
      (let emit ((v val))
        (cond
         ((hash-table? v)
          (let ((ks (%dcc-sort (hash-keys v) string<?)))
            (display "{" p)
            (let lp ((xs ks) (first? #t))
              (when (pair? xs)
                (unless first? (display "," p))
                (display (json->string (car xs)) p)
                (display ":" p)
                (emit (hash-ref v (car xs)))
                (lp (cdr xs) #f)))
            (display "}" p)))
         ((list? v)
          (display "[" p)
          (let lp ((xs v) (first? #t))
            (when (pair? xs)
              (unless first? (display "," p))
              (emit (car xs))
              (lp (cdr xs) #f)))
          (display "]" p))
         ((symbol? v)
          (display (json->string (symbol->string v)) p))
         (else
          (display (json->string v) p)))))))

(def (%dcc-domain-proto rt domain-id proto-overrides)
  (let ((ov (assq domain-id proto-overrides)))
    (if ov
      (cdr ov)
      (and (memq domain-id (dynamic-config-domain-ids rt))
           (dynamic-config-active-proto rt domain-id)))))

(def (dc-compute-bundle-digest-from-protos rt (proto-overrides '()))
  (let* ((dids (%dcc-sort (map symbol->string (dynamic-config-domain-ids rt)) string<?))
         (snap (make-hash-table)))
    (for-each
      (lambda (dname)
        (let ((did (string->symbol dname)))
          (let-values (((_c ent _n) (dc-resolve-rt-domain rt did)))
            (let* ((dom   (dc-domain-entry-domain-obj ent))
                   (proto (%dcc-domain-proto rt did proto-overrides)))
              (hash-put! snap dname (proto->json-hash (.@ dom contract) proto))))))
      dids)
    (hex-encode (sha256 (string->bytes (dc-canonical-json-string snap))))))

(def (dynamic-config-bundle-digest rt)
  (dc-compute-bundle-digest-from-protos rt '()))

(def (%dcc-profile-layers prof)
  (cond
   ((and (object? prof) (.has? prof n-layers)) (.@ prof n-layers))
   ((and (object? prof) (.has? prof num-layers)) (.@ prof num-layers))
   (else 32)))

(def (%dcc-profile-dense? prof)
  (and (object? prof)
       (.has? prof ffn-kind)
       (let* ((fk (.@ prof ffn-kind))
              (s  (cond ((symbol? fk) (symbol->string fk))
                        ((string? fk) fk)
                        (else ""))))
         (and (fx>= (string-length s) 5)
              (string=? (substring s 0 5) "dense")))))

(def (%dcc-make-obligation-row id ok? deps msg remediation)
  (hash ("id" id)
        ("ok" ok?)
        ("dependencies" deps)
        ("message" msg)
        ("remediation" remediation)))

;; Evaluate all four formal cross-domain obligations (`models x serving x headroom x concurrency`)
;; over live domains merged with optional staged `proto-overrides`.
(def (dc-evaluate-cross-domain-obligations rt (proto-overrides '()))
  (let* ((m-proto (%dcc-domain-proto rt 'models proto-overrides))
         (s-proto (%dcc-domain-proto rt 'serving proto-overrides))
         (h-proto (%dcc-domain-proto rt 'headroom proto-overrides))
         (c-proto (%dcc-domain-proto rt 'concurrency proto-overrides))
         (t-proto (%dcc-domain-proto rt 'tile-catalog proto-overrides))
         (e-proto (%dcc-domain-proto rt 'epistemic-annihilation proto-overrides))
         (act-ids (if (and (object? m-proto) (.slot? m-proto 'active-profile-ids))
                    (.@ m-proto active-profile-ids)
                    '()))
         (profs   (filter object? (map resolve-model-profile act-ids)))
         (min-layers (if (pair? profs)
                       (let lp ((xs (cdr profs)) (mn (%dcc-profile-layers (car profs))))
                         (if (null? xs)
                           mn
                           (let ((l (%dcc-profile-layers (car xs))))
                             (lp (cdr xs) (if (fx< l mn) l mn)))))
                       32))
         (has-dense? (let lp ((xs profs))
                       (cond
                        ((null? xs) #f)
                        ((%dcc-profile-dense? (car xs)) #t)
                        (else (lp (cdr xs))))))
         (active-count (length act-ids))
         (rows '()))
    ;; Obligation A: headroom.rolling-cold-layers < min active model n-layers
    (when (and (object? m-proto) (object? h-proto))
      (let* ((roll (if (.slot? h-proto 'rolling-cold-layers) (.@ h-proto rolling-cold-layers) 0))
             (ok?  (and (fixnum? roll) (fx< roll min-layers))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "headroom-within-model-layers"
                  ok?
                  '("models.active-profile-ids" "headroom.rolling-cold-layers")
                  (if ok?
                    (string-append "rolling-cold-layers (" (number->string roll)
                                   ") < min active model n-layers (" (number->string min-layers) ")")
                    (string-append "rolling-cold-layers (" (number->string roll)
                                   ") must be strictly less than min active model n-layers ("
                                   (number->string min-layers) ")"))
                  "Reduce headroom.rolling-cold-layers below active model n-layers or select a deeper ModelProfile.")
                rows))))

    ;; Obligation B: dense active model -> serving.slice-us * serving.max-tree-width <= 12000
    (when (and (object? m-proto) (object? s-proto))
      (let* ((sl   (.@ s-proto slice-us))
             (tw   (.@ s-proto max-tree-width))
             (prod (fx* sl tw))
             (ok?  (or (not has-dense?) (fx<= prod 12000))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "dense-model-vsync-budget"
                  ok?
                  '("models.active-profile-ids" "serving.slice-us" "serving.max-tree-width")
                  (if ok?
                    (if has-dense?
                      (string-append "dense VSync compute envelope " (number->string prod) " <= 12000")
                      "sparse-moe active models within VSync envelope")
                    (string-append "dense model active with slice-us * max-tree-width = "
                                   (number->string prod) " > 12000 VSync compute envelope"))
                  "Lower serving.slice-us or serving.max-tree-width so slice-us * max-tree-width <= 12000 for dense models.")
                rows))))

    ;; Obligation C: serving.enable-thinking -> thinking-max-tokens >= answer-max-tokens
    (when (object? s-proto)
      (let* ((en   (.@ s-proto enable-thinking))
             (tm   (.@ s-proto thinking-max-tokens))
             (am   (.@ s-proto answer-max-tokens))
             (ok?  (or (not en) (fx>= tm am))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "thinking-budget-envelope"
                  ok?
                  '("serving.enable-thinking" "serving.thinking-max-tokens" "serving.answer-max-tokens")
                  (if ok?
                    (if en
                      (string-append "thinking-max-tokens (" (number->string tm)
                                     ") >= answer-max-tokens (" (number->string am) ")")
                      "thinking disabled")
                    (string-append "thinking enabled but thinking-max-tokens (" (number->string tm)
                                   ") < answer-max-tokens (" (number->string am) ")"))
                  "Set serving.thinking-max-tokens >= serving.answer-max-tokens or disable enable-thinking.")
                rows))))

    ;; Obligation D: concurrency.pool-workers >= 1 and multi-model kv-slice-slabs >= active-count * 32
    (when (and (object? m-proto) (object? c-proto))
      (let* ((pw   (.@ c-proto pool-workers))
             (kv   (.@ c-proto kv-slice-slabs))
             (req  (fx* active-count 32))
             (ok?  (and (fx>= pw 1) (or (fx<= active-count 1) (fx>= kv req)))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "concurrency-matches-catalog"
                  ok?
                  '("models.active-profile-ids" "concurrency.pool-workers" "concurrency.kv-slice-slabs")
                  (if ok?
                    (string-append "pool-workers=" (number->string pw)
                                   " kv-slice-slabs=" (number->string kv)
                                   " satisfies " (number->string active-count) " active model(s)")
                    (string-append "multi-model catalog (" (number->string active-count)
                                   " models) requires concurrency.kv-slice-slabs >= "
                                   (number->string req) " (got " (number->string kv) ")"))
                  "Increase concurrency.kv-slice-slabs to at least 32 * active model count or reduce active-profile-ids.")
                rows))))

    ;; Obligation E: tile-catalog seal invariants & on-disk crystallized bundle preflight when configured
    (when (object? t-proto)
      (let* ((bdir   (if (.slot? t-proto 'catalog-bundle-dir) (.@ t-proto catalog-bundle-dir) ""))
             (seal?  (and (.slot? t-proto 'require-bundle-digest-seal) (.@ t-proto require-bundle-digest-seal)))
             (pin?   (and (.slot? t-proto 'turn-pin-catalog-snapshot) (.@ t-proto turn-pin-catalog-snapshot)))
             (noev?  (and (.slot? t-proto 'zero-hot-path-eval) (.@ t-proto zero-hot-path-eval)))
             (has-b? (and (string? bdir) (fx> (string-length bdir) 0)))
             (b-ok?  (or (not has-b?)
                         (and (host-storage-file-exists? (host-storage-path-expand "catalog-manifest.json" bdir))
                              (host-storage-file-exists? (host-storage-path-expand "hardware-calibration.json" bdir)))))
             (ok?    (and (eq? seal? #t) (eq? pin? #t) (eq? noev? #t) b-ok?)))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "tile-catalog-seal-and-bundle-preflight"
                  ok?
                  '("tile-catalog.catalog-bundle-dir" "tile-catalog.require-bundle-digest-seal")
                  (if ok?
                    (if has-b?
                      (string-append "crystallized tile-catalog bundle preflight verified at " bdir)
                      "default platform tile-catalog active with FNV-1a seal & turn-pin guards")
                    (string-append "tile-catalog bundle directory missing sealed manifest/calibration: " bdir))
                  "Point tile-catalog.catalog-bundle-dir to an FNV-1a-sealed bundle directory (or leave empty for built-in platform catalog).")
                rows))))

    ;; Obligation F: epistemic-annihilation x tile-catalog coupled 0-ULP / SRAM / quotient / k-anon safety (Lean 4 Theorem 56)
    (when (object? e-proto)
      (let* ((tile-sram (if (and (object? t-proto) (.slot? t-proto 'max-sram-ceiling-bytes))
                          (.@ t-proto max-sram-ceiling-bytes)
                          32768))
             (s32-cut   (.@ e-proto super32-base-cutoff-milli))
             (cps-sram  (.@ e-proto cps-sram-budget-bytes))
             (mimo-k    (.@ e-proto mimo-max-coalesced-streams))
             (mimo-frz  (.@ e-proto mimo-freeze-eos-slots))
             (q-kl      (.@ e-proto quotient-kl-limit-milli))
             (tj-sess   (.@ e-proto trace-jit-min-distinct-sessions))
             (tj-ent    (.@ e-proto trace-jit-max-entries))
             (tj-cand   (.@ e-proto trace-jit-max-candidates))
             (req-0ulp  (.@ e-proto require-zero-ulp-annihilation))
             (req-idem  (.@ e-proto require-idempotent-quotient))
             (sram-ok?  (and (fixnum? cps-sram) (fixnum? tile-sram)
                             (fx>= cps-sram 8192) (fx<= cps-sram tile-sram)))
             (ok?       (and sram-ok?
                             (eq? req-0ulp #t)
                             (eq? req-idem #t)
                             (eq? mimo-frz #t)
                             (fixnum? s32-cut) (fx>= s32-cut 18020)
                             (fixnum? mimo-k) (fx>= mimo-k 1) (fx<= mimo-k 32)
                             (fixnum? q-kl) (fx>= q-kl 0) (fx<= q-kl 250)
                             (fixnum? tj-sess) (fx>= tj-sess 2)
                             (fixnum? tj-ent) (fx>= tj-ent 16) (fx<= tj-ent 4096)
                             (fixnum? tj-cand) (fx>= tj-cand 16) (fx<= tj-cand 4096))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "epistemic-annihilation-coupled-safety"
                  ok?
                  '("epistemic-annihilation.cps-sram-budget-bytes"
                    "tile-catalog.max-sram-ceiling-bytes"
                    "epistemic-annihilation.super32-base-cutoff-milli"
                    "epistemic-annihilation.quotient-kl-limit-milli"
                    "epistemic-annihilation.trace-jit-min-distinct-sessions")
                  (if ok?
                    (string-append "cps-sram-budget-bytes (" (number->string cps-sram)
                                   ") <= tile-catalog.max-sram-ceiling-bytes (" (number->string tile-sram)
                                   ") with 0-ULP cutoff=" (number->string s32-cut)
                                   "m, KL<=" (number->string q-kl) "m, k-anon>=" (number->string tj-sess))
                    (if (not sram-ok?)
                      (string-append "epistemic-annihilation.cps-sram-budget-bytes (" (number->string cps-sram)
                                     ") exceeds tile-catalog.max-sram-ceiling-bytes (" (number->string tile-sram) ")")
                      "epistemic-annihilation formal safety invariants (0-ULP cutoff, idempotent KL, MIMO EOS freeze, or k-anon) violated"))
                  "Keep cps-sram-budget-bytes <= tile-catalog.max-sram-ceiling-bytes and preserve 0-ULP, idempotent quotient, and k-anonymity bounds.")
                rows))))

    ;; Obligation G: models x headroom residency & burst coherency (zero-gap MoE residency binding)
    (when (and (object? m-proto) (object? h-proto))
      (let* ((mb-n    (if (.slot? h-proto 'moe-burst-normal) (.@ h-proto moe-burst-normal) 16))
             (mb-w    (if (.slot? h-proto 'moe-burst-warn) (.@ h-proto moe-burst-warn) 10))
             (pf-cap  (if (.slot? h-proto 'prefill-cold-union-cap) (.@ h-proto prefill-cold-union-cap) 8))
             (thk-pct (if (.slot? h-proto 'think-min-bkl-residency-pct) (.@ h-proto think-min-bkl-residency-pct) 26))
             (scb-pct (if (.slot? h-proto 'bkl-single-cb-min-cap-pct) (.@ h-proto bkl-single-cb-min-cap-pct) 38))
             (mtp-mib (if (.slot? h-proto 'mtp-min-avail-mib) (.@ h-proto mtp-min-avail-mib) 24576))
             (mtp-cap (if (.slot? h-proto 'mtp-rollout-cap) (.@ h-proto mtp-rollout-cap) 3))
             (ua-suf? (if (.slot? h-proto 'unique-anchor-suffix-enabled) (.@ h-proto unique-anchor-suffix-enabled) #t))
             (moe-ok? (let lp ((xs profs))
                        (cond
                         ((null? xs) #t)
                         ((and (object? (car xs)) (.has? (car xs) n-routed-experts)
                               (let ((ne (.@ (car xs) n-routed-experts))) (and (fixnum? ne) (fx> ne 0))))
                          (and (object? (model-profile-expert-residency-profile (car xs)))
                               (lp (cdr xs))))
                         (else (lp (cdr xs))))))
             (ok?     (and moe-ok?
                           (fixnum? mb-n) (fx>= mb-n 8) (fx<= mb-n 32)
                           (fixnum? mb-w) (fx>= mb-w 4) (fx<= mb-w mb-n)
                           (fixnum? pf-cap) (fx>= pf-cap 4) (fx<= pf-cap 32)
                           (fixnum? thk-pct) (fx>= thk-pct 25) (fx<= thk-pct 75)
                           (fixnum? scb-pct) (fx>= scb-pct 25) (fx<= scb-pct 75)
                           (fixnum? mtp-mib) (fx>= mtp-mib 4096) (fx<= mtp-mib 24576)
                           (fixnum? mtp-cap) (fx>= mtp-cap 1) (fx<= mtp-cap 8)
                           (boolean? ua-suf?))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "headroom-serving-residency-coherency"
                  ok?
                  '("models.active-profile-ids"
                    "headroom.moe-burst-normal"
                    "headroom.moe-burst-warn"
                    "headroom.think-min-bkl-residency-pct"
                    "headroom.mtp-min-avail-mib")
                  (if ok?
                    (string-append "moe-burst=" (number->string mb-n) "/" (number->string mb-w)
                                   ", prefill-cold-cap=" (number->string pf-cap)
                                   ", think-bkl-min=" (number->string thk-pct) "%"
                                   ", mtp-avail>=" (number->string mtp-mib) "MiB (cap="
                                   (number->string mtp-cap) "), all sparse-MoE profiles bound")
                    "headroom MoE burst/prefill/thinking/MTP envelope or sparse-MoE expert-residency-profile binding invalid")
                  "Ensure every sparse-MoE ModelProfile binds expert-residency-profile and keep headroom burst/MTP/thinking thresholds within contract bounds.")
                rows))))

    (let* ((ordered (reverse rows))
           (failed  (filter (lambda (r) (not (hash-get r "ok"))) ordered)))
      (values (null? failed) ordered failed))))

(def (dynamic-config-doctor-hash rt)
  (let-values (((ok? rows failed) (dc-evaluate-cross-domain-obligations rt '())))
    (hash ("ok" ok?)
          ("bundle_digest" (dynamic-config-bundle-digest rt))
          ("checked_count" (length rows))
          ("failed_count" (length failed))
          ("obligations" rows))))

(def (dynamic-config-bundle-export-hash rt)
  (let* ((dids   (%dcc-sort (map symbol->string (dynamic-config-domain-ids rt)) string<?))
         (doms   (make-hash-table))
         (gens   (make-hash-table))
         (digest (dynamic-config-bundle-digest rt)))
    (for-each
      (lambda (dname)
        (let ((did (string->symbol dname)))
          (let-values (((_c ent _n) (dc-resolve-rt-domain rt did)))
            (let* ((dom  (dc-domain-entry-domain-obj ent))
                   (snap (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire))))
              (hash-put! gens dname (vector-ref snap 0))
              (hash-put! doms dname (proto->json-hash (.@ dom contract) (vector-ref snap 1)))))))
      dids)
    (let-values (((doc-ok? _rows failed) (dc-evaluate-cross-domain-obligations rt '())))
      (hash ("ok" #t)
            ("bundle_digest" digest)
            ("doctor_ok" doc-ok?)
            ("doctor_failed_count" (length failed))
            ("active_gens" gens)
            ("domains" doms)))))

(def (dynamic-config-presets-catalog-hash (catalog DefaultWorkloadPresetCatalog.))
  (let* ((names (%dcc-sort (map symbol->string (list-workload-presets catalog)) string<?))
         (rows  (map (lambda (n)
                       (workload-preset->summary-hash (resolve-workload-preset n catalog)))
                     names)))
    (hash ("ok" #t)
          ("preset_count" (length rows))
          ("presets" rows))))
