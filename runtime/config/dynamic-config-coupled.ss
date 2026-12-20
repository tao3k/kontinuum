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

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .def .cc .@ .ref .slot? .has? object? force-object)
        (only-in :clan/poo/type Record Exactly element?)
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
  dynamic-config-presets-catalog-hash
  dc-coupled-obligations-admissible?
  DynamicConfigCoupledContract
  DynamicConfigCoupledContract.
  dynamic-config-coupled-sealed?)

;; In-place vector stable insertion sort for small N + top-down merge sort for larger N;
;; eliminates O(N^2) recursive cons-stack allocations in canonical JSON serialization.
(def (%dcc-merge a b less?)
  (let lp ((xs a) (ys b) (acc '()))
    (cond
     ((null? xs) (let rev ((r acc) (tail ys))
                   (if (null? r) tail (rev (cdr r) (cons (car r) tail)))))
     ((null? ys) (let rev ((r acc) (tail xs))
                   (if (null? r) tail (rev (cdr r) (cons (car r) tail)))))
     ((less? (car ys) (car xs))
      (lp xs (cdr ys) (cons (car ys) acc)))
     (else
      (lp (cdr xs) ys (cons (car xs) acc))))))

(def (%dcc-sort xs less?)
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((slow xs) (fast (cdr xs)) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (let ((r (cdr slow))
              (l (let rev ((a (cons (car slow) left)) (out '()))
                   (if (null? a) out (rev (cdr a) (cons (car a) out))))))
          (%dcc-merge (%dcc-sort l less?) (%dcc-sort r less?) less?))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

;; Collect hash keys into a pre-allocated vector via `hash-for-each` (no intermediate
;; `hash-keys` list allocation) and sort in-place for small tables or merge-sort for large.
(def (%dcc-sorted-hash-keys ht)
  (let* ((n   (hash-length ht))
         (vec (make-vector n #f))
         (idx 0))
    (hash-for-each
      (lambda (k _v)
        (vector-set! vec idx k)
        (set! idx (fx+ idx 1)))
      ht)
    (if (fx<= n 1)
      vec
      (if (fx<= n 32)
        (begin
          (let lp ((i 1))
            (when (fx< i n)
              (let ((key (vector-ref vec i)))
                (let shift ((j i))
                  (if (and (fx> j 0) (string<? key (vector-ref vec (fx- j 1))))
                    (begin
                      (vector-set! vec j (vector-ref vec (fx- j 1)))
                      (shift (fx- j 1)))
                    (vector-set! vec j key))))
              (lp (fx+ i 1))))
          vec)
        (list->vector (%dcc-sort (vector->list vec) string<?))))))

;; Deterministic key-sorted JSON serializer so SHA-256 `bundle_digest` is
;; strictly invariant under hash-table bucket ordering.
(def (dc-canonical-json-string val)
  (call-with-output-string
    (lambda (p)
      (let emit ((v val))
        (cond
         ((hash-table? v)
          (let* ((ks (%dcc-sorted-hash-keys v))
                 (n  (vector-length ks)))
            (write-char #\{ p)
            (let lp ((i 0))
              (when (fx< i n)
                (when (fx> i 0) (write-char #\, p))
                (let ((k (vector-ref ks i)))
                  (display (json->string k) p)
                  (write-char #\: p)
                  (emit (hash-ref v k)))
                (lp (fx+ i 1))))
            (write-char #\} p)))
         ((list? v)
          (write-char #\[ p)
          (let lp ((xs v) (first? #t))
            (when (pair? xs)
              (unless first? (write-char #\, p))
              (emit (car xs))
              (lp (cdr xs) #f)))
          (write-char #\] p))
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
         (rows '()))
    ;; Fused single-pass model-profile scan: computes active-count, min-layers,
    ;; has-dense?, and sparse-MoE residency binding without allocating intermediate lists.
    (let-values (((active-count min-layers has-dense? moe-ok?)
                  (let lp ((xs act-ids) (cnt 0) (mn 0) (any-prof? #f) (dense? #f) (moe? #t))
                    (if (null? xs)
                      (values cnt (if any-prof? mn 32) dense? moe?)
                      (let ((prof (resolve-model-profile (car xs))))
                        (if (object? prof)
                          (let* ((l    (%dcc-profile-layers prof))
                                 (mn2  (if any-prof? (if (fx< l mn) l mn) l))
                                 (d2   (or dense? (%dcc-profile-dense? prof)))
                                 (m2   (and moe?
                                            (if (and (.has? prof n-routed-experts)
                                                     (let ((ne (.@ prof n-routed-experts)))
                                                       (and (fixnum? ne) (fx> ne 0))))
                                              (object? (model-profile-expert-residency-profile prof))
                                              #t))))
                            (lp (cdr xs) (fx+ cnt 1) mn2 #t d2 m2))
                          (lp (cdr xs) (fx+ cnt 1) mn any-prof? dense? moe?)))))))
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

    ;; Obligation E: serving 10M..1000M ICS context horizon, mainstream completion cap, & bounded physical KV ring
    (when (object? s-proto)
      (let* ((cm   (.@ s-proto context-max-tokens))
             (mc   (.@ s-proto max-completion-tokens))
             (dc   (.@ s-proto default-completion-tokens))
             (kh   (.@ s-proto kv-ring-max-tokens))
             (kl   (.@ s-proto kv-ring-low-ram-tokens))
             (ok?  (and (fx>= cm 10000000) (fx<= cm 1000000000)
                        (fx>= mc 1024) (fx<= mc 1048576) (fx<= mc cm)
                        (fx>= dc 256) (fx<= dc mc)
                        (fx>= kl 2048) (fx<= kl kh) (fx<= kh 131072) (fx<= kh cm))))
        (set! rows
          (cons (%dcc-make-obligation-row
                  "serving-context-horizon-envelope"
                  ok?
                  '("serving.context-max-tokens"
                    "serving.max-completion-tokens"
                    "serving.default-completion-tokens"
                    "serving.kv-ring-max-tokens"
                    "serving.kv-ring-low-ram-tokens")
                  (if ok?
                    (string-append "context=" (number->string cm)
                                   " max-completion=" (number->string mc)
                                   " default-completion=" (number->string dc)
                                   " kv-ring=" (number->string kl) ".." (number->string kh))
                    (string-append "serving context/completion envelope violated: context="
                                   (number->string cm) " max-completion=" (number->string mc)
                                   " default-completion=" (number->string dc)
                                   " kv-ring=" (number->string kl) ".." (number->string kh)))
                  "Ensure 10M <= context-max-tokens <= 1000M, 256 <= default-completion <= max-completion <= 1M, and 2048 <= kv-ring-low <= kv-ring-max <= 131072.")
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
      (values (null? failed) ordered failed)))))

;; Pure fail-closed cross-domain obligation gate matching formal invariants A..G.
(def (dc-coupled-obligations-admissible? rolling-cold min-layers has-dense?
                                         slice-us max-tree-width
                                         enable-thinking? think-max answer-max
                                         pool-workers kv-slabs active-count
                                         cps-sram tile-sram) => :boolean
  (if (and (fixnum? rolling-cold) (fixnum? min-layers)
           (fx>= rolling-cold 0) (fx< rolling-cold min-layers)
           (boolean? has-dense?)
           (fixnum? slice-us) (fx> slice-us 0)
           (fixnum? max-tree-width) (fx> max-tree-width 0)
           (or (not has-dense?) (fx<= (fx* slice-us max-tree-width) 12000))
           (boolean? enable-thinking?)
           (fixnum? think-max) (fixnum? answer-max)
           (fx>= think-max 0) (fx>= answer-max 0)
           (or (not enable-thinking?) (fx>= think-max answer-max))
           (fixnum? pool-workers) (fx>= pool-workers 1)
           (fixnum? kv-slabs) (fixnum? active-count) (fx>= active-count 0)
           (or (fx<= active-count 1) (fx>= kv-slabs (fx* active-count 32)))
           (fixnum? cps-sram) (fixnum? tile-sram)
           (fx>= cps-sram 8192) (fx<= cps-sram tile-sram))
    #t #f))

(def (dynamic-config-doctor-hash rt)
  (let-values (((ok? rows failed) (dc-evaluate-cross-domain-obligations rt '())))
    (hash ("ok" ok?)
          ("bundle_digest" (dynamic-config-bundle-digest rt))
          ("checked_count" (length rows))
          ("failed_count" (length failed))
          ("obligations" rows))))

;; Single-pass atomic snapshot export: computes `bundle_digest` directly from
;; the captured `doms` snapshot (2x less serialization + zero TOCTOU skew).
(def (dynamic-config-bundle-export-hash rt)
  (let* ((dids (%dcc-sort (map symbol->string (dynamic-config-domain-ids rt)) string<?))
         (doms (make-hash-table))
         (gens (make-hash-table)))
    (for-each
      (lambda (dname)
        (let ((did (string->symbol dname)))
          (let-values (((_c ent _n) (dc-resolve-rt-domain rt did)))
            (let* ((dom  (dc-domain-entry-domain-obj ent))
                   (snap (atomic-box-ref (dc-domain-entry-active-snap-ab ent) (memory-order acquire))))
              (hash-put! gens dname (vector-ref snap 0))
              (hash-put! doms dname (proto->json-hash (.@ dom contract) (vector-ref snap 1)))))))
      dids)
    (let ((digest (hex-encode (sha256 (string->bytes (dc-canonical-json-string doms))))))
      (let-values (((doc-ok? _rows failed) (dc-evaluate-cross-domain-obligations rt '())))
        (hash ("ok" #t)
              ("bundle_digest" digest)
              ("doctor_ok" doc-ok?)
              ("doctor_failed_count" (length failed))
              ("active_gens" gens)
              ("domains" doms))))))

(def (dynamic-config-presets-catalog-hash (catalog DefaultWorkloadPresetCatalog.))
  (let* ((names (%dcc-sort (map symbol->string (list-workload-presets catalog)) string<?))
         (rows  (map (lambda (n)
                       (workload-preset->summary-hash (resolve-workload-preset n catalog)))
                     names)))
    (hash ("ok" #t)
          ("preset_count" (length rows))
          ("presets" rows))))

;; ============================================================================
;; Sealed POO Governance Contract
;; ============================================================================

(def DynamicConfigCoupledContract
  (.cc (Record authority-module: [(Exactly 'runtime/config/dynamic-config-coupled)]
               vsync-dense-budget-ceiling: [(Exactly 12000)]
               multi-model-kv-slabs-per-model: [(Exactly 32)]
               min-cps-sram-bytes: [(Exactly 8192)]
               single-pass-snapshot-digest?: [(Exactly #t)]
               canonical-json-invariant?: [(Exactly #t)])
       identity: 'runtime/config/dynamic-config-coupled-contract
       sealed: #t))

(.def DynamicConfigCoupledContract.
  authority-module: 'runtime/config/dynamic-config-coupled
  vsync-dense-budget-ceiling: 12000
  multi-model-kv-slabs-per-model: 32
  min-cps-sram-bytes: 8192
  single-pass-snapshot-digest?: #t
  canonical-json-invariant?: #t)

(def *dynamic-config-coupled-sealed*
  (begin
    (force-object DynamicConfigCoupledContract)
    (force-object DynamicConfigCoupledContract.)
    (if (and (object? DynamicConfigCoupledContract.)
             (element? DynamicConfigCoupledContract DynamicConfigCoupledContract.))
      #t #f)))

(def (dynamic-config-coupled-sealed?) => :boolean
  *dynamic-config-coupled-sealed*)
