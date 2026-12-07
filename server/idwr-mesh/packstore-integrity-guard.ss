;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Cross-Restart Manifest Cryptographic Tamper/Corruption
;;; Guard & Tier-3 PackStore Integrity Verification
;;; (`server/idwr-mesh/packstore-integrity-guard.ss`, `REQ-IDWR-85`,
;;; 242-Mutant / 32nd Verified IDWR SysML v2 Milestone!).
;;;   Pure Native EMMU Cache + 100% `:std/encoding/json`:
;;;     - Deterministic FIPS 180-4 SHA-256 Split-Merkle manifest sealing via
;;;       `c-kont-emmu-split-merkle` over canonical manifest metadata.
;;;     - Fail-closed strict JSON parsing & schema/hex structural validation
;;;       BEFORE mutating any paged session table or EMMU arena slot.
;;;     - Cryptographic tamper detection (`409 manifest_tamper_detected`),
;;;       JSON corruption rejection (`409 manifest_corrupt`), and live `.kpack`
;;;       generational replay guard (`409 pack_generation_mismatch`) with ZERO
;;;       partial state leakage and ZERO crashes.

(export MeshPackstoreIntegrityGuard.
        packstore-manifest-canonical-bytes
        packstore-manifest-seal-digest
        packstore-manifest-parse-strict
        packstore-manifest-verify-doc
        packstore-integrity-guard-contract-admitted?)

(import :tao3k/kontinuum/runtime/emmu-kv/superwave-pure-ops
        (only-in :clan/poo/object .def)
        :std/encoding/json
        :tao3k/kontinuum/csrc/ffi-emmu
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(def MANIFEST-FORMAT-V1 "kontinuum-packstore-manifest-v1")
(def MANIFEST-SEAL-SIG  "kontinuum-packstore-manifest-seal-v1")

(def %strict-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "packstore-integrity-guard missing key" k))))

(def (%str->u8 s)
  (let* ((n (string-length s))
         (v (make-u8vector n 0)))
    (let lp ((i 0))
      (when (< i n)
        (u8vector-set! v i (bitwise-and (char->integer (string-ref s i)) 255))
        (lp (+ i 1))))
    v))

(def (%u8->full-hex v)
  (let* ((hex "0123456789abcdef")
         (n   (u8vector-length v))
         (out (open-output-string)))
    (let lp ((i 0))
      (when (< i n)
        (let ((b (u8vector-ref v i)))
          (write-char (string-ref hex (arithmetic-shift b -4)) out)
          (write-char (string-ref hex (bitwise-and b 15)) out))
        (lp (+ i 1))))
    (get-output-string out)))

(def (%hex-char? ch)
  (let ((c (char->integer ch)))
    (or (and (>= c 48) (<= c 57))
        (and (>= c 97) (<= c 102))
        (and (>= c 65) (<= c 70)))))

(def (%valid-hex-len? s expected-len)
  (and (string? s)
       (= (string-length s) expected-len)
       (let lp ((i 0))
         (cond ((>= i expected-len) #t)
               ((%hex-char? (string-ref s i)) (lp (+ i 1)))
               (else #f)))))

(def (%valid-hex-even? s)
  (and (string? s)
       (even? (string-length s))
       (let ((n (string-length s)))
         (let lp ((i 0))
           (cond ((>= i n) #t)
                 ((%hex-char? (string-ref s i)) (lp (+ i 1)))
                 (else #f))))))

(def (%emit-field! out tag val)
  (display tag out)
  (write-char #\= out)
  (display val out)
  (write-char #\| out))

(.def (MeshPackstoreIntegrityGuard. self)
  cache-engine: 'emmu-cache
  seal-algo:    'fips-180-4-sha256-split-merkle
  role:         'cross-restart-manifest-cryptographic-tamper-and-corruption-guard)

;; Build canonical byte preimage from all authenticated manifest metadata fields
;; (excluding `manifest_sha256_hex` itself and transient filesystem `pack_path`).
(def (packstore-manifest-canonical-bytes doc)
  (let ((out (open-output-string)))
    (%emit-field! out "fmt"  (or (hash-get doc "format") ""))
    (%emit-field! out "eng"  (or (hash-get doc "cache_engine") ""))
    (%emit-field! out "nat"  (or (hash-get doc "emmu_cache_native_only") 0))
    (%emit-field! out "gen"  (or (hash-get doc "pack_generation") 0))
    (%emit-field! out "live" (or (hash-get doc "live_entries") 0))
    (%emit-field! out "retr" (or (hash-get doc "retracted_entries") 0))
    (let ((sessions (let ((s (hash-get doc "sessions"))) (if (list? s) s '()))))
      (%emit-field! out "ns" (length sessions))
      (for-each
        (lambda (s-ht)
          (when (hash-table? s-ht)
            (%emit-field! out "sid"  (or (hash-get s-ht "session_id") ""))
            (%emit-field! out "odom" (or (hash-get s-ht "owner_domain") 0))
            (%emit-field! out "smdl" (or (hash-get s-ht "model_id") ""))
            (%emit-field! out "kmax" (or (hash-get s-ht "k_max") 0))
            (%emit-field! out "clk"  (or (hash-get s-ht "clock") 0))
            (%emit-field! out "ncid" (or (hash-get s-ht "next_cid") 0))
            (%emit-field! out "uniq" (or (hash-get s-ht "uniq_rows") 0))
            (%emit-field! out "evic" (or (hash-get s-ht "evictions") 0))
            (let ((clist (let ((c (hash-get s-ht "clusters"))) (if (list? c) c '()))))
              (%emit-field! out "nc" (length clist))
              (for-each
                (lambda (c-ht)
                  (when (hash-table? c-ht)
                    (%emit-field! out "cid"  (or (hash-get c-ht "cid") 0))
                    (%emit-field! out "csid" (or (hash-get c-ht "csid") ""))
                    (%emit-field! out "cdom" (or (hash-get c-ht "dom") 0))
                    (%emit-field! out "cmdl" (or (hash-get c-ht "model_id") ""))
                    (%emit-field! out "hdim" (or (hash-get c-ht "hidden_dim") 0))
                    (%emit-field! out "fill" (or (hash-get c-ht "filled") 0))
                    (%emit-field! out "ltrn" (or (hash-get c-ht "last_turn") 0))
                    (%emit-field! out "hsp"  (or (hash-get c-ht "h_spine_hex") ""))
                    (%emit-field! out "psp"  (or (hash-get c-ht "parent_sp_hex") ""))
                    (%emit-field! out "gh"   (or (hash-get c-ht "ghost_hex") ""))
                    (let ((gs (let ((g (hash-get c-ht "ghost_sigs_hex"))) (if (list? g) g '()))))
                      (%emit-field! out "ngs" (length gs))
                      (for-each (lambda (g) (%emit-field! out "gs" g)) gs))))
                clist))))
        sessions))
    (%str->u8 (get-output-string out))))

;; Compute deterministic 64-hex FIPS 180-4 SHA-256 Split-Merkle body-committed digest (`H_dirty`) via C11 EMMU:
;;   H_dirty = SHA256("kont-emmu-dirty-v1" | H_spine(MANIFEST-SEAL-SIG) | SHA256(canonical_body) | 0^32)
(def (packstore-manifest-seal-digest doc)
  (let* ((sig  (%str->u8 MANIFEST-SEAL-SIG))
         (body (packstore-manifest-canonical-bytes doc))
         (hsp  (make-u8vector 32 0))
         (hdr  (make-u8vector 32 0)))
    (emmu-split-merkle-pure! 0 sig (u8vector-length sig)
                              body (u8vector-length body)
                              (make-u8vector 0) 0 hsp hdr)
    (%u8->full-hex hdr)))

;; Strict `:std/encoding/json` parse: returns hash-table on valid JSON object, `#f` on
;; syntax error, truncation, empty input, or non-object JSON root.
(def (packstore-manifest-parse-strict raw-str)
  (if (or (not (string? raw-str)) (= (string-length raw-str) 0))
    #f
    (with-exception-catcher
      (lambda (_e) #f)
      (lambda ()
        (let ((obj (string->json raw-str %strict-json-read-opts)))
          (if (hash-table? obj) obj #f))))))

(def (%validate-cluster-ht c-ht parent-dom)
  (and (hash-table? c-ht)
       (integer? (hash-get c-ht "cid"))
       (string?  (hash-get c-ht "csid"))
       (> (string-length (hash-get c-ht "csid")) 0)
       (integer? (hash-get c-ht "dom"))
       (= (hash-get c-ht "dom") parent-dom)
       (string?  (hash-get c-ht "model_id"))
       (integer? (hash-get c-ht "hidden_dim"))
       (> (hash-get c-ht "hidden_dim") 0)
       (integer? (hash-get c-ht "filled"))
       (integer? (hash-get c-ht "last_turn"))
       (%valid-hex-len?  (hash-get c-ht "h_spine_hex") 64)
       (%valid-hex-even? (hash-get c-ht "parent_sp_hex"))
       (%valid-hex-len?  (hash-get c-ht "ghost_hex") 32)
       (let ((gs (hash-get c-ht "ghost_sigs_hex")))
         (and (list? gs)
              (let lp ((xs gs))
                (cond ((null? xs) #t)
                      ((%valid-hex-len? (car xs) 32) (lp (cdr xs)))
                      (else #f)))))))

(def (%validate-sessions-and-count sessions)
  (if (not (list? sessions))
    #f
    (let lp-s ((xs sessions) (tot-c 0))
      (if (null? xs)
        tot-c
        (let ((s-ht (car xs)))
          (if (not (and (hash-table? s-ht)
                        (string?  (hash-get s-ht "session_id"))
                        (> (string-length (hash-get s-ht "session_id")) 0)
                        (integer? (hash-get s-ht "owner_domain"))
                        (> (hash-get s-ht "owner_domain") 0)
                        (string?  (hash-get s-ht "model_id"))
                        (list?    (hash-get s-ht "clusters"))))
            #f
            (let ((pdom (hash-get s-ht "owner_domain"))
                  (cl   (hash-get s-ht "clusters")))
              (let lp-c ((cs cl) (n 0))
                (cond ((null? cs) (lp-s (cdr xs) (+ tot-c n)))
                      ((%validate-cluster-ht (car cs) pdom) (lp-c (cdr cs) (+ n 1)))
                      (else #f))))))))))

;; Fail-closed verification BEFORE any session table or EMMU arena mutation!
(def (packstore-manifest-verify-doc doc pack-stats-alist)
  (cond
   ((not (hash-table? doc))
    `((ok . #f) (status . 409) (error . "manifest_corrupt")))
   ((not (and (equal? (hash-get doc "format") MANIFEST-FORMAT-V1)
              (equal? (hash-get doc "cache_engine") "emmu-cache")
              (equal? (hash-get doc "emmu_cache_native_only") 1)
              (integer? (hash-get doc "pack_generation"))
              (integer? (hash-get doc "live_entries"))
              (integer? (hash-get doc "retracted_entries"))
              (%valid-hex-len? (hash-get doc "manifest_sha256_hex") 64)))
    `((ok . #f) (status . 409) (error . "manifest_corrupt")))
   (else
    ;; Verify cryptographic SHA-256 Split-Merkle seal FIRST so any field tamper
    ;; (including flipping `owner_domain` vs cluster `dom`) returns `manifest_tamper_detected`.
    (let* ((stored-seal   (string-downcase (hash-get doc "manifest_sha256_hex")))
           (computed-seal (packstore-manifest-seal-digest doc)))
      (if (not (string=? stored-seal computed-seal))
        `((ok . #f) (status . 409) (error . "manifest_tamper_detected")
          (stored-seal . ,stored-seal) (computed-seal . ,computed-seal))
        (let ((tot-clusters (%validate-sessions-and-count (hash-get doc "sessions"))))
          (if (not tot-clusters)
            `((ok . #f) (status . 409) (error . "manifest_corrupt"))
            (let* ((doc-gen   (hash-get doc "pack_generation"))
                   (live-gen  (%alist-ref pack-stats-alist 'generation))
                   (live-ents (%alist-ref pack-stats-alist 'live-entries)))
              (if (or (not (= doc-gen live-gen))
                      (< live-ents tot-clusters))
                `((ok . #f) (status . 409) (error . "pack_generation_mismatch")
                  (manifest-generation . ,doc-gen) (pack-generation . ,live-gen)
                  (live-entries . ,live-ents) (manifest-clusters . ,tot-clusters))
                `((ok . #t) (status . 200)
                  (manifest-sha256-hex . ,stored-seal)
                  (pack-generation . ,doc-gen)
                  (verified-clusters . ,tot-clusters)))))))))))

;; C11 Formal Contract Admission Wrapper (`REQ-IDWR-85` — 242-Mutant / 32nd SysML v2!)
(def (packstore-integrity-guard-contract-admitted?
      emmu-native planes-disjoint manifest-sealed tamper-409 corrupt-409 gen-409
      partial-leaks crashes auto-reh-ok reh-clusters active-ram-after
      post-recalls post-recall-sys post-ood-after post-early-exits
      self-heal-200 forged-seal-rej cross-leaks disk-reads native-json cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector emmu-native planes-disjoint manifest-sealed tamper-409 corrupt-409 gen-409
                      partial-leaks crashes auto-reh-ok reh-clusters active-ram-after
                      post-recalls post-recall-sys post-ood-after post-early-exits
                      self-heal-200 forged-seal-rej cross-leaks disk-reads native-json cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-packstore-integrity-guard-admitted v) 1)))
