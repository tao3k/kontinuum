;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Plane-2 PEFT Delta-Strata Content Fingerprinting & Sub-Layer Causal
;;; Partitioning (`runtime/residency/delta-strata-fingerprint.ss`, ADR-0099 x ADR-0105).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; Extracted from `server/delta-strata-rest.ss` to keep control-plane modules slim and
;;; to share canonical IEEE-754 binary32 FNV-64 weight digests across runtime & server.
;;;
;;; Sub-layer KV/GDN causal classification (`post-kv-delta-target?`):
;;;   - Sequence-mixing output projections (`o_proj`, `out_proj`) and FFN/MLP projections
;;;     (`gate_proj`, `up_proj`, `down_proj`, `gate_up_proj`, `w1`, `w2`, `w3`, `fc1`, `fc2`)
;;;     execute strictly AFTER layer `L`'s KV cache / GDN recurrent state `S_L` is written;
;;;     they mutate ONLY the residual stream entering layer `L + 1`.
;;;   - Pre-KV projections (`q_proj`, `k_proj`, `v_proj`, `qkv_proj`, `in_proj`, `conv1d`, ...)
;;;     AND any unrecognized/custom target module FAIL CLOSED as `pre-kv` (isolating layer `L`).

(import :clan/poo/object
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle)

(export +post-kv-delta-targets+
        fnv64-hex
        fnv64-f32vec-mix
        sort-strings-asc
        sort-deltas-by-id
        delta-weight-fnv64-hex
        delta-layer-content-sig
        post-kv-delta-target?
        bundle-layer-sigs
        bundle-content-fnv64)

;; Canonical post-KV target modules executing strictly after layer `L`'s KV/GDN write.
;; Any symbol absent from this list fails closed as pre-KV (conservative isolation at `L`).
(def +post-kv-delta-targets+
  '(o_proj out_proj gate_proj up_proj down_proj gate_up_proj w1 w2 w3 fc1 fc2))

(def (fnv64-hex (v : :integer)) => :string
  (let* ((s   (number->string (bitwise-and v #xFFFFFFFFFFFFFFFF) 16))
         (pad (max 0 (- 16 (string-length s)))))
    (string-append (make-string pad #\0) s)))

;; Exact IEEE-754 binary32 weight-bit FNV-1a digest so even a 1-ULP LoRA weight
;; swap with identical `(bundle_id, rank, scale_bps, norm_bps)` mutates the seal!
(def (fnv64-f32vec-mix (h0 : :integer) vec) => :integer
  (if (not (f32vector? vec))
    h0
    (let ((n (f32vector-length vec))
          (prime #x100000001B3)
          (mask  #xFFFFFFFFFFFFFFFF))
      (let lp ((i 0) (h h0))
        (if (fx>= i n)
          h
          (let* ((w  (flonum->f32-bits (f32vector-ref vec i)))
                 (h1 (bitwise-and (* (bitwise-xor h  (bitwise-and w #xFF)) prime) mask))
                 (h2 (bitwise-and (* (bitwise-xor h1 (bitwise-and (arithmetic-shift w -8) #xFF)) prime) mask))
                 (h3 (bitwise-and (* (bitwise-xor h2 (bitwise-and (arithmetic-shift w -16) #xFF)) prime) mask))
                 (h4 (bitwise-and (* (bitwise-xor h3 (bitwise-and (arithmetic-shift w -24) #xFF)) prime) mask)))
            (lp (fx+ i 1) h4)))))))

(def (sort-strings-asc (xs : :list))
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (cond ((null? ys) (list x))
                    ((string<? x (car ys)) (cons x ys))
                    (else (cons (car ys) (ins (cdr ys)))))))))))

(def (sort-deltas-by-id (ds : :list)) => :list
  (let lp ((rest ds) (acc '()))
    (if (null? rest)
      acc
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (cond ((null? ys) (list x))
                    ((string<? (symbol->string (.@ x id))
                               (symbol->string (.@ (car ys) id)))
                     (cons x ys))
                    (else (cons (car ys) (ins (cdr ys)))))))))))

(def (delta-weight-fnv64-hex d) => :string
  (let* ((wh0 #xCBF29CE484222325)
         (wh1 (fnv64-f32vec-mix wh0 (.@ d a-f32)))
         (wh2 (fnv64-f32vec-mix wh1 (.@ d b-f32))))
    (fnv64-hex wh2)))

;; Name-free canonical layer-delta signature (omits `id`/`bundle-id` so two adapters
;; with identical active deltas — or empty deltas — on shallow layers `0..k-1` share
;; identical `layer_prefix_seals[0..k-1]`, while even 1-ULP changes diverge strictly!).
(def (delta-layer-content-sig d) => :string
  (string-append
    (symbol->string (.@ d role)) "|"
    (symbol->string (.@ d dtype)) "|"
    (number->string (.@ d layer)) "|"
    (symbol->string (.@ d target-module)) "|"
    (number->string (.@ d rank)) "|"
    (number->string (.@ d d-in)) "|"
    (number->string (.@ d d-out)) "|"
    (number->string (.@ d scale-bps)) "|"
    (number->string (.@ d norm-bps)) "|"
    (delta-weight-fnv64-hex d)))

(def (post-kv-delta-target? (tmod : :symbol)) => :boolean
  (if (memq tmod +post-kv-delta-targets+) #t #f))

;; Partition a bundle's deltas ONCE into a 5-element vector:
;;   `#(pre-sigs all-layer-ht lm-head-sigs pre-kv-ht post-kv-ht)`
;;   - `layer == -1 && target == 'lm_head` -> post-backbone `lm-head-sigs`
;;   - `layer < 0` (anything else, e.g. `embed_tokens`) -> fail-closed `pre-sigs`
;;   - `layer >= 0` -> `all-layer-ht[layer]`, AND split into `post-kv-ht[layer]`
;;     (strictly known post-KV targets) vs `pre-kv-ht[layer]` (pre-KV + unknown fail-closed).
(def (bundle-layer-sigs bdl)
  (let ((ds          (.call bdl .all-deltas))
        (pre-acc     '())
        (lm-acc      '())
        (layer-ht    (make-hash-table-eq))
        (pre-kv-ht   (make-hash-table-eq))
        (post-kv-ht  (make-hash-table-eq)))
    (for-each
      (lambda (d)
        (let ((lyr (.@ d layer))
              (tmd (.@ d target-module))
              (sig (delta-layer-content-sig d)))
          (cond
           ((and (= lyr -1) (eq? tmd 'lm_head))
            (set! lm-acc (cons sig lm-acc)))
           ((< lyr 0)
            (set! pre-acc (cons sig pre-acc)))
           (else
            (hash-put! layer-ht lyr (cons sig (or (hash-get layer-ht lyr) '())))
            (if (post-kv-delta-target? tmd)
              (hash-put! post-kv-ht lyr (cons sig (or (hash-get post-kv-ht lyr) '())))
              (hash-put! pre-kv-ht  lyr (cons sig (or (hash-get pre-kv-ht  lyr) '()))))))))
      ds)
    (for-each (lambda (ht)
                (for-each (lambda (lyr)
                            (hash-put! ht lyr (sort-strings-asc (hash-get ht lyr))))
                          (hash-keys ht)))
              (list layer-ht pre-kv-ht post-kv-ht))
    (vector (sort-strings-asc pre-acc)
            layer-ht
            (sort-strings-asc lm-acc)
            pre-kv-ht
            post-kv-ht)))

(def (bundle-content-fnv64 bdl) => :string
  (let* ((ds (sort-deltas-by-id (.call bdl .all-deltas)))
         (parts
           (map (lambda (d)
                  (string-append (symbol->string (.@ d id)) "|" (delta-layer-content-sig d)))
                ds)))
    (fnv64-hex
      (fnv64-string
        (apply string-append
               (cons (string-append "bdl-v1|"
                                    (symbol->string (.@ bdl bundle-id)) "|"
                                    (number->string (.@ bdl domain-tag)) "|"
                                    (number->string (.@ bdl total-norm-bps)))
                     (map (lambda (s) (string-append ";" s)) parts)))))))
