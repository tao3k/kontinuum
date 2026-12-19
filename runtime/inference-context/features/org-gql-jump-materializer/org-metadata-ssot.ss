;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-metadata-ssot
;;;
;;; Constitutional Single Source of Truth (`Rule 8` × `Law 1` × `Law 8`):
;;;   ALL Inference Engine Metadata lives natively inside canonical `.org`
;;;   `:PROPERTIES:` / `:EMUU_META:` CST drawers — ZERO shadow sidecar JSON/SQLite
;;;   stores, ZERO LLM prompt token tax (`0` extra tokens via Orgize AST byte-span
;;;   stripping), ZERO spurious `EMUU-KV` `DRed` invalidations on metadata write-back,
;;;   and ZERO warmup turns on cold process restart (Turn-1 `Plane 0` MoE hydration!).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Lean 4: `OrgNativeUnifiedMetadataSsotSafety.lean` (Theorems OM-1a..4 & `[RED-NEG-OM-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsOrgNativeUnifiedMetadataSpec.lean` (6/6 PASS, 4/4 mutants caught).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `Any`, ZERO globals.

(import (only-in :clan/poo/object .def .ref .slot? object?)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/error exception->string)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 org-apply-edits
                 org-edit-upsert-properties
                 org-edit-delete-properties)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/paths
                 normalize-confined-org-path)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.
                 ArgmaxInvariantCert.
                 BoundedKlCert.
                 CanonicalQuotientCert.
                 coerce-information-certificate)
        "./org-contract-bridge.ss"
        "./org-babel-graph.ss"
        "./holographic-corouting.ss")

(export
  +emmu-meta-property-keys+
  OrgMetadataSsot.
  (struct-out ics-org-section-metadata)
  (struct-out ics-org-root-layer-directives)
  (struct-out ics-org-hydration-receipt)
  org-meta-encode-section-properties
  org-meta-decode-section-properties
  ics-bytes->hex-lower
  ics-hex->u8vector
  ics-cert->meta-string
  ics-meta-string->cert
  ics-org-format-babel-digests-manifest
  ics-org-extract-section-metadata-from-scanned
  ics-org-extract-root-layer-directives
  ics-org-upsert-section-metadata-certified
  ics-org-strip-all-emmu-meta-certified
  ics-org-hydrate-certified-metadata
  ics-org-query-sections-by-meta
  ics-org-layer-from-pure-org
  ics-resolve-pure-org-layer-dag)

(def +emmu-meta-property-keys+
  '("EMUU_META_HOLOGRAM"
    "EMUU_META_MODEL_FP"
    "EMUU_META_RAW_DIGEST"
    "EMUU_META_ANCHOR_DIGEST"
    "EMUU_META_CONTENT_DIGEST"
    "EMUU_META_DISCLOSURE"
    "EMUU_META_SUPER32_CERT"
    "EMUU_META_DRED_EPOCH"
    "EMUU_META_TENANT"
    "EMUU_META_BABEL_DIGESTS"
    "EMUU_META_OMISSION_PCT"))

;; ============================================================================
;; 1. Canonical Structs & Open POO / CLOS-MOP Metadata Protocol (`OrgMetadataSsot.`)
;; ============================================================================

(defstruct ics-org-section-metadata
  ((section-id       : :string)
   (hologram-hex     : :string)  ;; lowercase hex of `<= 128 B` FNV-64/32 sealed `"HOLO"`
   (model-fp         : :integer)
   (raw-digest       : :string)  ;; immutable semantic raw-content-digest (meta-stripped!)
   (anchor-digest    : :string)  ;; Stratum-0 Anchor content-digest binding
   (content-digest   : :string)  ;; disclosure-tagged content-digest
   (disclosure-level : :symbol)  ;; 'L0 | 'L1 | 'L2 | 'L3
   (super32-cert-sym : :symbol)  ;; 'zero-ulp-exact | 'argmax-invariant | 'bounded-kl | 'canonical-quotient
   (dred-epoch       : :fixnum)
   (tenant-domain    : :string)
   (babel-digests    : :string)  ;; compact `name:src8:res8,...` Babel provenance manifest
   (omission-pct     : :fixnum)
   (wire-bytes       : :fixnum)
   (signature-opt    : :t))      ;; `#f` or verified `holographic-corouting-signature`
  transparent: #t
  final: #t)

(defstruct ics-org-root-layer-directives
  ((layer-id          : :t)      ;; `#f` or `:EMUU_LAYER_ID:`
   (extends-paths     : :list)   ;; `:EMUU_EXTENDS:` / `#+EMUU_EXTENDS:` parent `.org` paths
   (policy-paths      : :list)   ;; `:EMUU_POLICY_LAYERS:` / `#+EMUU_POLICY_LAYERS:` policy `.org` paths
   (verify-track      : :t)      ;; `#f` or `:EMUU_VERIFY_TRACK:`
   (last-turn-summary : :t))     ;; `#f` or `:EMUU_META_LAST_TURN:`
  transparent: #t
  final: #t)

(defstruct ics-org-hydration-receipt
  ((admitted-signatures   : :list)   ;; list of `(section-id sig effective-cert)`
   (hydrated-count        : :fixnum)
   (rejected-stale-count  : :fixnum)
   (rejected-model-count  : :fixnum)
   (rejected-tenant-count : :fixnum)
   (rejected-corrupt-count : :fixnum)
   (effective-certificate : :t)
   (total-wire-bytes      : :fixnum)
   (sidecar-count         : :fixnum)) ;; ALWAYS `0`!
  transparent: #t
  final: #t)

(.def OrgMetadataSsot.
  feature-name:        'inference-context-org-native-unified-metadata-ssot
  implementation-name: 'poo-mop-zero-sidecar-zero-token-tax-org-metadata-ssot
  zero-sidecars?:      #t
  zero-token-tax?:     #t
  zero-spurious-dred?: #t)

(.defgeneric org-meta-encode-section-properties (codec meta))
(.defgeneric org-meta-decode-section-properties (codec section-id props-alist))

;; ============================================================================
;; 2. Deterministic Bounded Hex, Certificate & Babel Digest Codecs (`OM-1c`)
;; ============================================================================

(def +hex-chars+ "0123456789abcdef")

(def (ics-bytes->hex-lower (bv : :u8vector)) => :string
  (let* ((n   (u8vector-length bv))
         (out (make-string (fx* n 2) #\0)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((b (u8vector-ref bv i)))
          (string-set! out (fx* i 2) (string-ref +hex-chars+ (fxarithmetic-shift-right b 4)))
          (string-set! out (fx+ (fx* i 2) 1) (string-ref +hex-chars+ (fxand b 15)))
          (lp (fx+ i 1)))))
    out))

(def (%hex-nibble (c : :char)) => :fixnum
  (let ((k (char->integer c)))
    (cond
      ((and (fx>= k 48) (fx<= k 57))  (fx- k 48))
      ((and (fx>= k 97) (fx<= k 102)) (fx- k 87))
      ((and (fx>= k 65) (fx<= k 70))  (fx- k 55))
      (else -1))))

;; Fail-closed hex decoder (`#f` on odd length, non-hex char, or `> max-bytes`).
(def (ics-hex->u8vector (hx : :string) (max-bytes : :fixnum := +hologram-wire-max-bytes+))
  (let* ((s (string-trim hx))
         (n (string-length s)))
    (if (or (fx= n 0) (not (fx= (fxand n 1) 0)) (fx> (fxquotient n 2) max-bytes))
      #f
      (let* ((nb  (fxquotient n 2))
             (out (make-u8vector nb 0)))
        (let lp ((i 0))
          (if (fx>= i nb)
            out
            (let ((hi (%hex-nibble (string-ref s (fx* i 2))))
                  (lo (%hex-nibble (string-ref s (fx+ (fx* i 2) 1)))))
              (if (or (fx< hi 0) (fx< lo 0))
                #f
                (begin
                  (u8vector-set! out i (fxior (fxarithmetic-shift-left hi 4) lo))
                  (lp (fx+ i 1)))))))))))

(def (ics-cert->meta-string cert-or-sym) => :string
  (let ((eps (hologram-cert-eps-micro cert-or-sym)))
    (cond
      ((fx<= eps 0)     "zero-ulp-exact")
      ((fx<= eps 500)   "argmax-invariant")
      ((fx<= eps 20000) "bounded-kl")
      (else             "canonical-quotient"))))

(def (ics-meta-string->cert raw)
  (let ((s (if (string? raw) (string-downcase (string-trim raw)) "")))
    (cond
      ((string=? s "zero-ulp-exact")     ZeroUlpExactCert.)
      ((string=? s "argmax-invariant")   ArgmaxInvariantCert.)
      ((string=? s "bounded-kl")         BoundedKlCert.)
      ((string=? s "canonical-quotient") CanonicalQuotientCert.)
      (else ZeroUlpExactCert.))))

(def (%meta-string->cert-sym raw) => :symbol
  (let ((s (if (string? raw) (string-downcase (string-trim raw)) "")))
    (cond
      ((string=? s "argmax-invariant")   'argmax-invariant)
      ((string=? s "bounded-kl")         'bounded-kl)
      ((string=? s "canonical-quotient") 'canonical-quotient)
      (else                              'zero-ulp-exact))))

(def (%short8 (dec-str : :string)) => :string
  (let ((n (string->number dec-str)))
    (if (exact-integer? n)
      (let ((hx (number->string (bitwise-and n #xffffffff) 16)))
        (if (fx>= (string-length hx) 8) (substring hx 0 8) hx))
      (substring dec-str 0 (min 8 (string-length dec-str))))))

(def (ics-org-format-babel-digests-manifest (sec-blocks : :list)) => :string
  (if (null? sec-blocks)
    ""
    (string-join
      (map (lambda (b)
             (using (blk b :- ics-org-babel-block)
               (string-append blk.name ":" (%short8 blk.source-digest) ":"
                              (if blk.has-results? (%short8 blk.results-digest) "none"))))
           sec-blocks)
      ",")))

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%parse-int-or (raw : :t) (defv : :integer)) => :integer
  (if (not (string? raw))
    defv
    (let ((n (string->number (string-trim raw))))
      (if (exact-integer? n) n defv))))

(def (%parse-disclosure-tier raw) => :symbol
  (if (not (string? raw))
    'L3
    (let ((u (string-upcase (string-trim raw))))
      (cond ((string=? u "L0") 'L0)
            ((string=? u "L1") 'L1)
            ((string=? u "L2") 'L2)
            (else 'L3)))))

;; Default CLOS-MOP property encoder & decoder for `OrgMetadataSsot.`.
(without-observation
  (lambda ()
    (.defmethod (org-meta-encode-section-properties (c (prototype OrgMetadataSsot.)) meta)
      (using (m meta :- ics-org-section-metadata)
        (let ((ps (list (cons "EMUU_META_HOLOGRAM"       m.hologram-hex)
                        (cons "EMUU_META_MODEL_FP"       (number->string m.model-fp))
                        (cons "EMUU_META_RAW_DIGEST"     m.raw-digest)
                        (cons "EMUU_META_ANCHOR_DIGEST"  m.anchor-digest)
                        (cons "EMUU_META_CONTENT_DIGEST" m.content-digest)
                        (cons "EMUU_META_DISCLOSURE"     (symbol->string m.disclosure-level))
                        (cons "EMUU_META_SUPER32_CERT"   (symbol->string m.super32-cert-sym))
                        (cons "EMUU_META_DRED_EPOCH"     (number->string m.dred-epoch))
                        (cons "EMUU_META_TENANT"         m.tenant-domain))))
          (let* ((ps1 (if (fx> (string-length m.babel-digests) 0)
                        (append ps (list (cons "EMUU_META_BABEL_DIGESTS" m.babel-digests)))
                        ps))
                 (ps2 (if (fx> m.omission-pct 0)
                        (append ps1 (list (cons "EMUU_META_OMISSION_PCT" (number->string m.omission-pct))))
                        ps1)))
            ps2))))
    (.defmethod (org-meta-decode-section-properties (c (prototype OrgMetadataSsot.)) sec-id props)
      (let ((hhex (%prop-ci props "EMUU_META_HOLOGRAM")))
        (if (not (and (string? hhex) (fx> (string-length (string-trim hhex)) 0)))
          #f
          (let* ((mfp   (%parse-int-or (%prop-ci props "EMUU_META_MODEL_FP") -1))
                 (rdig  (or (%prop-ci props "EMUU_META_RAW_DIGEST") ""))
                 (adig  (or (%prop-ci props "EMUU_META_ANCHOR_DIGEST") ""))
                 (cdig  (or (%prop-ci props "EMUU_META_CONTENT_DIGEST") ""))
                 (dlev  (%parse-disclosure-tier (%prop-ci props "EMUU_META_DISCLOSURE")))
                 (csym  (%meta-string->cert-sym (%prop-ci props "EMUU_META_SUPER32_CERT")))
                 (dep   (:- (max 0 (%parse-int-or (%prop-ci props "EMUU_META_DRED_EPOCH") 0)) :fixnum))
                 (tdom  (or (%prop-ci props "EMUU_META_TENANT") ""))
                 (bdig  (or (%prop-ci props "EMUU_META_BABEL_DIGESTS") ""))
                 (opct  (:- (max 0 (%parse-int-or (%prop-ci props "EMUU_META_OMISSION_PCT") 0)) :fixnum))
                 (bv    (ics-hex->u8vector hhex +hologram-wire-max-bytes+))
                 (wb    (if bv (u8vector-length bv) (fxquotient (string-length (string-trim hhex)) 2)))
                 (sig   (and bv (fx> (string-length adig) 0) (fx> (string-length cdig) 0)
                             (hologram-decode-signature-u8 bv sec-id adig cdig))))
            (make-ics-org-section-metadata
              sec-id (string-trim hhex) mfp rdig adig cdig dlev csym dep tdom bdig opct wb sig)))))))

;; ============================================================================
;; 3. Single-Pass Extraction, Parser-Verified Upsert & Direct Metadata Query
;; ============================================================================

;; Extract all persisted `ics-org-section-metadata` records directly from an
;; already-scanned `org-scan-projection-document` object (ZERO re-parsing!).
(def (ics-org-extract-section-metadata-from-scanned
       scanned
       codec: (codec OrgMetadataSsot.)) => :list
  (let* ((headlines (filter (lambda (h) (fx= (.ref h 'level) 1)) (.ref scanned 'headlines)))
         (acc '()))
    (let lp ((xs headlines) (idx 0))
      (when (pair? xs)
        (let* ((h     (car xs))
               (props (.ref h 'properties))
               (sid   (or (%prop-ci props "ID") (string-append "org-sec-" (number->string idx))))
               (m     (org-meta-decode-section-properties codec sid props)))
          (when m (set! acc (cons (cons sid m) acc)))
          (lp (cdr xs) (fx+ idx 1)))))
    (reverse acc)))

(def (%split-paths (raw : :t)) => :list
  (if (not (string? raw))
    '()
    (let ((acc '()))
      (for-each
        (lambda (tok)
          (for-each
            (lambda (sub)
              (let ((s (string-trim sub)))
                (when (fx> (string-length s) 0) (set! acc (cons s acc)))))
            (string-split tok #\,)))
        (string-split (string-trim raw) #\space))
      (reverse acc))))

;; Extract pure-Org document-root inheritance directives (`:EMUU_EXTENDS:`,
;; `:EMUU_POLICY_LAYERS:`, `:EMUU_LAYER_ID:`, `:EMUU_VERIFY_TRACK:`, `:EMUU_META_LAST_TURN:`)
;; eliminating any need for external `.layer.json` sidecar files (`Theorem OM-4`)!
(def (ics-org-extract-root-layer-directives scanned) => ics-org-root-layer-directives
  (let* ((rprops (.ref scanned 'root-props))
         (kws    (.ref scanned 'keywords))
         (kw-vals (lambda (k)
                    (apply append
                           (map (lambda (ko) (%split-paths (.ref ko 'value)))
                                (filter (lambda (ko) (string-ci=? (.ref ko 'key) k)) kws)))))
         (ext-p  (ics-babel-dedup-strings
                   (append (%split-paths (%prop-ci rprops "EMUU_EXTENDS"))
                           (kw-vals "EMUU_EXTENDS"))))
         (pol-p  (ics-babel-dedup-strings
                   (append (%split-paths (%prop-ci rprops "EMUU_POLICY_LAYERS"))
                           (kw-vals "EMUU_POLICY_LAYERS")
                           (kw-vals "EMUU_POLICY")))))
    (make-ics-org-root-layer-directives
      (%prop-ci rprops "EMUU_LAYER_ID")
      ext-p pol-p
      (%prop-ci rprops "EMUU_VERIFY_TRACK")
      (%prop-ci rprops "EMUU_META_LAST_TURN"))))

;; Atomically persist engine metadata into canonical `.org` `:PROPERTIES:` drawers
;; strictly via `orgize`'s parser-verified `org-edit-upsert-properties` + `org-apply-edits`!
;; Rejects cross-tenant writes fail-closed (`[RED-NEG-OM-3]`) and preserves `0` prompt
;; token tax & `0` spurious `DRed` (`Theorems OM-1a / OM-2a`).
(def (ics-org-upsert-section-metadata-certified
       (org-text : :string)
       (metadata-records : :list)
       caller-tenant: (caller-tenant #f)
       owner-tenants-alist: (owner-tenants '())
       root-meta-pairs: (root-meta-pairs '())
       codec: (codec OrgMetadataSsot.))
  (let ((ops-rev '())
        (sec-rev '())
        (denied  #f))
    (for-each
      (lambda (rec)
        (unless denied
          (using (m rec :- ics-org-section-metadata)
            (let* ((own-p (assoc m.section-id owner-tenants))
                   (own-t (and own-p (cdr own-p))))
              (cond
                ((and (string? caller-tenant) (string? own-t) (fx> (string-length own-t) 0)
                      (not (string=? caller-tenant own-t)))
                 (set! denied 'cross-tenant-metadata-writeback-rejected))
                ((fx> m.wire-bytes +hologram-wire-max-bytes+)
                 (set! denied 'hologram-wire-budget-exceeded))
                (else
                 (let ((pairs (org-meta-encode-section-properties codec m)))
                   (set! ops-rev (cons (org-edit-upsert-properties m.section-id pairs #f) ops-rev))
                   (set! sec-rev (cons m.section-id sec-rev)))))))))
      metadata-records)
    (when (and (not denied) (pair? root-meta-pairs))
      (let* ((scn (org-scan-projection-document org-text))
             (hls (filter (lambda (h) (fx= (.ref h 'level) 1)) (.ref scn 'headlines)))
             (anc (or (find (lambda (h)
                              (let ((st (%prop-ci (.ref h 'properties) "EMUU_STRATUM")))
                                (and (string? st) (string=? (string-trim st) "0"))))
                            hls)
                      (and (pair? hls) (car hls))))
             (aid (and anc (%prop-ci (.ref anc 'properties) "ID"))))
        (when (and (string? aid) (fx> (string-length aid) 0))
          (set! ops-rev (cons (org-edit-upsert-properties aid root-meta-pairs #f) ops-rev)))))
    (cond
      (denied (values #f denied org-text '()))
      ((null? ops-rev) (values #t 'no-metadata-ops org-text '()))
      (else
       (with-catch
         (lambda (err)
           (values #f (string->symbol (string-append "orgize-upsert-failed:" (exception->string err)))
                   org-text '()))
         (lambda ()
           (let* ((upd (org-apply-edits org-text (reverse ops-rev)))
                  (out (if (string? upd) upd (.ref upd 'output))))
             (values #t 'metadata-upserted-certified out (reverse sec-rev)))))))))

;; Parser-verified deletion of ALL `:EMUU_META_*:` keys across every section.
(def (ics-org-strip-all-emmu-meta-certified (org-text : :string))
  (let* ((scn (org-scan-projection-document org-text))
         (hls (filter (lambda (h) (fx= (.ref h 'level) 1)) (.ref scn 'headlines)))
         (ops '()))
    (for-each
      (lambda (h)
        (let* ((props (.ref h 'properties))
               (sid   (%prop-ci props "ID"))
               (mkeys (filter ics-org-emmu-meta-key? (map car props))))
          (when (and (string? sid) (pair? mkeys))
            (set! ops (cons (org-edit-delete-properties sid mkeys) ops)))))
      hls)
    (if (null? ops)
      (values #t 'no-emmu-meta-present org-text)
      (with-catch
        (lambda (err)
          (values #f (string->symbol (string-append "orgize-delete-failed:" (exception->string err)))
                  org-text))
        (lambda ()
          (let* ((upd (org-apply-edits org-text (reverse ops)))
                 (out (if (string? upd) upd (.ref upd 'output))))
            (values #t 'emmu-meta-stripped out)))))))

;; ============================================================================
;; 4. Four-Witness Fail-Closed Cold-Start Hydration Gate (`OM-2b, OM-3a..3c`)
;; ============================================================================

;; Hydrate persisted `:EMUU_META_*:` holograms from a single-pass `scanned` Org
;; document into verified `holographic-corouting-signature`s on a brand-new cold
;; start (ZERO sidecars, ZERO prior in-memory state!).
;; Enforces ALL 4+1 witnesses fail-closed:
;;   1. Valid `"HOLO"` magic + FNV-32 checksum + `wire-bytes <= 128 B` (`[RED-NEG-OM-4]`)
;;   2. `model-fp == live-model-fp` (`[RED-NEG-OM-2]`)
;;   3. `raw-digest == live-sec.raw-content-digest` AND `anchor-digest == live-anchor.content-digest` (`[RED-NEG-OM-1]`)
;;   4. `tenant-domain == caller-tenant-id` AND `sig.tenant-domain-tag == caller-domain-tag` (`[RED-NEG-OM-3]`)
;;   5. Monotone `InformationCertificate.` meet (`eff-eps <= caller-eps`, `[RED-NEG-OM-4]`).
(def (ics-org-hydrate-certified-metadata
       scanned
       (live-sections : :list)
       (live-model-fp : :integer)
       (caller-tenant-id : :string)
       (caller-domain-tag : :fixnum)
       caller-cert: (caller-cert ArgmaxInvariantCert.)
       codec: (codec OrgMetadataSsot.)) => ics-org-hydration-receipt
  (let* ((meta-al  (ics-org-extract-section-metadata-from-scanned scanned codec: codec))
         (sec-ht   (let ((ht (make-hash-table)))
                     (for-each (lambda (s) (hash-put! ht (ics-org-element-section-spec-id s) s)) live-sections)
                     ht))
         (anc-sec  (find (lambda (s) (fx= (ics-org-element-section-spec-emmu-stratum s) 0)) live-sections))
         (anc-dig  (if anc-sec (ics-org-element-section-spec-content-digest anc-sec) ""))
         (adm-rev  '())
         (r-stale  0)
         (r-model  0)
         (r-tenant 0)
         (r-corrupt 0)
         (tot-wb   0)
         (eff-cert (coerce-information-certificate caller-cert)))
    (for-each
      (lambda (kv)
        (let* ((sid (car kv))
               (m   (:- (cdr kv) ics-org-section-metadata))
               (sec (hash-get sec-ht sid))
               (sig (ics-org-section-metadata-signature-opt m)))
          (when sec
            (let ((live-rdig (ics-org-element-section-spec-raw-content-digest sec))
                  (sec-tdom  (ics-org-element-section-spec-tenant-domain sec)))
              (cond
                ;; Witness 1: `"HOLO"` magic, FNV-32 checksum, `<= 128 B` wire bound
                ((or (not (holographic-corouting-signature? sig))
                     (fx> (ics-org-section-metadata-wire-bytes m) +hologram-wire-max-bytes+)
                     (fx> (holographic-corouting-signature-wire-bytes sig) +hologram-wire-max-bytes+))
                 (set! r-corrupt (fx+ r-corrupt 1)))
                ;; Witness 4: Strict tenant isolation (section + metadata + sealed binary header!)
                ((or (not (string=? (ics-org-section-metadata-tenant-domain m) caller-tenant-id))
                     (not (fx= (holographic-corouting-signature-tenant-domain-tag sig) caller-domain-tag))
                     (and (string? sec-tdom) (fx> (string-length sec-tdom) 0)
                          (not (string=? sec-tdom caller-tenant-id))))
                 (set! r-tenant (fx+ r-tenant 1)))
                ;; Witness 2: Exact model fingerprint match (cross-model fail-closed!)
                ((or (not (= (ics-org-section-metadata-model-fp m) live-model-fp))
                     (not (= (holographic-corouting-signature-model-fingerprint sig) live-model-fp)))
                 (set! r-model (fx+ r-model 1)))
                ;; Witness 3: Exact semantic raw-content-digest & Stratum-0 Anchor digest match!
                ((or (not (string=? (ics-org-section-metadata-raw-digest m) live-rdig))
                     (not (string=? (ics-org-section-metadata-anchor-digest m) anc-dig)))
                 (set! r-stale (fx+ r-stale 1)))
                ;; All 4 witnesses verified -> Witness 5 monotone `InformationCertificate.` meet!
                (else
                 (let* ((s    (:- sig holographic-corouting-signature))
                        (mc   (hologram-cert-meet eff-cert (holographic-corouting-signature-cert-eps-micro s)))
                        (mc2  (hologram-cert-meet mc (hologram-cert-eps-micro
                                                       (ics-meta-string->cert
                                                         (symbol->string
                                                           (ics-org-section-metadata-super32-cert-sym m))))))
                        (rebuilt (make-holographic-corouting-signature
                                   sid
                                   (holographic-corouting-signature-tenant-domain-tag s)
                                   (holographic-corouting-signature-model-fingerprint s)
                                   (ics-org-section-metadata-anchor-digest m)
                                   (ics-org-section-metadata-content-digest m)
                                   live-rdig
                                   #f
                                   (holographic-corouting-signature-hot-expert-coords s)
                                   (holographic-corouting-signature-super32-anchor-blocks s)
                                   (hologram-cert-eps-micro mc2)
                                   (holographic-corouting-signature-observation-count s)
                                   (ics-org-section-metadata-dred-epoch m)
                                   (holographic-corouting-signature-wire-bytes s))))
                   (set! eff-cert mc2)
                   (set! tot-wb (fx+ tot-wb (holographic-corouting-signature-wire-bytes rebuilt)))
                   (set! adm-rev (cons (list sid rebuilt mc2) adm-rev)))))))))
      meta-al)
    (let ((adm (reverse adm-rev)))
      (make-ics-org-hydration-receipt
        adm (length adm) r-stale r-model r-tenant r-corrupt eff-cert tot-wb 0))))

;; Direct metadata query over Org Elements `:PROPERTIES:` (`predicate-alist` of `(key . val)`).
(def (ics-org-query-sections-by-meta scanned (predicate-alist : :list)) => :list
  (let ((hls (filter (lambda (h) (fx= (.ref h 'level) 1)) (.ref scanned 'headlines)))
        (acc '()))
    (let lp ((xs hls) (idx 0))
      (when (pair? xs)
        (let* ((h     (car xs))
               (props (.ref h 'properties))
               (sid   (or (%prop-ci props "ID") (string-append "org-sec-" (number->string idx))))
               (ok?   (let plp ((ps predicate-alist))
                        (if (null? ps) #t
                          (let* ((kv  (car ps))
                                 (val (%prop-ci props (car kv))))
                            (and (string? val)
                                 (string-ci=? (string-trim val) (string-trim (cdr kv)))
                                 (plp (cdr ps))))))))
          (when ok? (set! acc (cons sid acc)))
          (lp (cdr xs) (fx+ idx 1)))))
    (reverse acc)))

;; ============================================================================
;; 5. Sidecar-Free Pure-Org Layer DAG Composition (`Theorem OM-4`, 0 `.layer.json`)
;; ============================================================================

(def (%org-path-dirname (p : :string)) => :string
  (let lp ((i (fx- (string-length p) 1)))
    (cond
      ((fx< i 0) "")
      ((char=? (string-ref p i) #\/) (substring p 0 i))
      (else (lp (fx- i 1))))))

;; Recursively construct a native `agentic-ai-lab` `OrgContextLayer.` POO DAG
;; directly from pure `.org` `:EMUU_EXTENDS:` & `:EMUU_POLICY_LAYERS:` root
;; directives with strict 3-color cycle detection (`SCC = 0`, ZERO `.layer.json`!).
(def (ics-org-layer-from-pure-org
       (entry-path : :string)
       read-source-fn
       max-depth: (max-depth : :fixnum := 16))
  (let ((norm-entry (normalize-confined-org-path "" entry-path))
        (visiting   (make-hash-table))
        (built      (make-hash-table)))
    (letrec ((build-node
              (lambda (rel-path role depth)
                (when (fx> depth max-depth)
                  (error "Pure-Org layer DAG exceeded max depth" rel-path depth))
                (let ((p (normalize-confined-org-path "" rel-path)))
                  (cond
                    ((hash-key? built p) (hash-get built p))
                    ((hash-key? visiting p)
                     (error "Cycle detected in pure-Org :EMUU_EXTENDS: / :EMUU_POLICY_LAYERS: DAG" p))
                    (else
                     (hash-put! visiting p #t)
                     (let* ((src  (read-source-fn p))
                            (dir  (%org-path-dirname p))
                            (scn  (org-scan-projection-document src))
                            (dirs (ics-org-extract-root-layer-directives scn))
                            (lid  (or (ics-org-root-layer-directives-layer-id dirs)
                                      (string-append "pure-org/" p)))
                            (pol-layers
                             (map (lambda (pp)
                                    (build-node (normalize-confined-org-path dir pp) 'policy (fx+ depth 1)))
                                  (ics-org-root-layer-directives-policy-paths dirs)))
                            (doc-layers
                             (map (lambda (ep)
                                    (build-node (normalize-confined-org-path dir ep) 'document (fx+ depth 1)))
                                  (ics-org-root-layer-directives-extends-paths dirs)))
                            (layer (make-org-context-layer
                                     lid
                                     role: role
                                     source-path: p
                                     source-text: src
                                     extends: (append pol-layers doc-layers))))
                       (hash-remove! visiting p)
                       (hash-put! built p layer)
                       layer)))))))
      (build-node norm-entry 'document 0))))

;; Sidecar-free end-to-end pure-Org layer DAG resolution delegating directly to
;; `ics-resolve-org-contract-layer-dag` (enforces `SCC = 0`, single Stratum-0
;; Anchor, and monotone `EMUU_VERIFY_TRACK` with ZERO `.layer.json` files!).
(def (ics-resolve-pure-org-layer-dag
       (entry-path : :string)
       read-source-fn
       catalog: (catalog InferenceContextOrgContractCatalog)
       generation: (generation : :fixnum := 1)) => ics-org-layer-resolution
  (with-catch
    (lambda (err)
      (make-ics-org-layer-resolution
        #f 'pure-org-layer-cycle-or-invalid (exception->string err)
        "" '() '() '() '() '() '() #f))
    (lambda ()
      (let ((root-layer (ics-org-layer-from-pure-org entry-path read-source-fn)))
        (ics-resolve-org-contract-layer-dag
          root-layer read-source-fn catalog: catalog generation: generation)))))
