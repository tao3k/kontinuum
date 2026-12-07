;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Pure Hexagonal Codec & FIPS 180-4 SHA-256 Seal Helpers for ADR-0132:
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`runtime/emmu/durable-checkpoint-codec.ss`).

(import :std/encoding/json
        :tao3k/kontinuum/csrc/ffi-durable-streaming-checkpoint)

(export +dsc-cap-all+
        +dsc-format-tag+
        +dsc-default-ttl-ms+
        DurableCheckpointRecord
        DurableCheckpointRecord?
        make-DurableCheckpointRecord
        DurableCheckpointRecord-session-id
        DurableCheckpointRecord-tenant-domain
        DurableCheckpointRecord-session-key-hash
        DurableCheckpointRecord-epoch-gen
        DurableCheckpointRecord-total-tokens
        DurableCheckpointRecord-committed-seq
        DurableCheckpointRecord-chunk-tokens
        DurableCheckpointRecord-slot-bytes
        DurableCheckpointRecord-created-ms
        DurableCheckpointRecord-ttl-ms
        DurableCheckpointRecord-quarantine-latched?
        DurableCheckpointRecord-audit-exact?
        DurableCheckpointRecord-geometry-digest
        DurableCheckpointRecord-seal-hex
        durable-streaming-checkpoint-caps
        emmu-has-durable-streaming-checkpoint?
        compute-dsc-geometry-digest
        compute-dsc-session-key-hash
        seal-durable-checkpoint-record
        dsc-now-ms
        dsc-exact-nonneg-int?
        dsc-u64-safe
        dsc-safe-filename-key
        dsc-ensure-dir!
        dsc-read-file-string
        dsc-write-atomic-string!
        dsc-decode-slot-status
        dsc-decode-origin
        dsc-decode-recovery-status
        dsc-decode-rotation-action
        dsc-record->params-u64
        dsc-record->json-string
        dsc-parse-checkpoint-json)

(def +dsc-cap-all+        31)
(def +dsc-format-tag+     "kontinuum-durable-stream-checkpoint")
(def +dsc-default-ttl-ms+ 300000)

(def %dsc-json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct DurableCheckpointRecord
  (session-id tenant-domain session-key-hash epoch-gen total-tokens
   committed-seq chunk-tokens slot-bytes created-ms ttl-ms
   quarantine-latched? audit-exact? geometry-digest seal-hex)
  final: #t)

(def (dsc-now-ms)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))))

(def (dsc-exact-nonneg-int? x)
  (and (integer? x) (exact? x) (>= x 0)))

(def (%u32-safe x)
  (if (dsc-exact-nonneg-int? x) (min x 4294967295) 0))

(def (dsc-u64-safe x)
  (if (dsc-exact-nonneg-int? x) (min x 18446744073709551615) 0))

(def (%str->ascii-u8 s)
  (let* ((n (string-length s))
         (v (make-u8vector n 0)))
    (let lp ((i 0))
      (when (< i n)
        (u8vector-set! v i (bitwise-and (char->integer (string-ref s i)) 255))
        (lp (+ i 1))))
    v))

(def (%u8->hex v)
  (let* ((digits "0123456789abcdef")
         (n (u8vector-length v))
         (out (open-output-string)))
    (let lp ((i 0))
      (when (< i n)
        (let ((b (u8vector-ref v i)))
          (write-char (string-ref digits (arithmetic-shift b -4)) out)
          (write-char (string-ref digits (bitwise-and b 15)) out))
        (lp (+ i 1))))
    (get-output-string out)))

(def (%hex-val ch)
  (let ((c (char->integer ch)))
    (cond ((and (>= c 48) (<= c 57)) (- c 48))
          ((and (>= c 97) (<= c 102)) (+ 10 (- c 97)))
          ((and (>= c 65) (<= c 70)) (+ 10 (- c 65)))
          (else #f))))

(def (%hex->u8-32 s)
  (if (or (not (string? s)) (not (= (string-length s) 64)))
    #f
    (let ((out (make-u8vector 32 0)))
      (let lp ((i 0))
        (if (= i 32)
          out
          (let ((hi (%hex-val (string-ref s (* i 2))))
                (lo (%hex-val (string-ref s (+ (* i 2) 1)))))
            (if (and hi lo)
              (begin (u8vector-set! out i (+ (* hi 16) lo)) (lp (+ i 1)))
              #f)))))))

(def (dsc-safe-filename-key sid)
  (let* ((n (string-length sid))
         (out (open-output-string)))
    (let lp ((i 0))
      (when (< i n)
        (let* ((ch (string-ref sid i))
               (c  (char->integer ch)))
          (if (or (and (>= c 48) (<= c 57))
                  (and (>= c 65) (<= c 90))
                  (and (>= c 97) (<= c 122))
                  (char=? ch #\-) (char=? ch #\_))
            (write-char ch out)
            (write-char #\_ out)))
        (lp (+ i 1))))
    (get-output-string out)))

(def (dsc-ensure-dir! dir)
  (unless (file-exists? dir)
    (with-exception-catcher (lambda (_e) #f) (lambda () (create-directory* dir)))))

(def (dsc-read-file-string path)
  (if (not (file-exists? path))
    #f
    (with-exception-catcher
      (lambda (_e) #f)
      (lambda ()
        (call-with-input-file path
          (lambda (p)
            (let ((out (open-output-string)))
              (let lp ()
                (let ((ch (read-char p)))
                  (unless (eof-object? ch) (write-char ch out) (lp))))
              (get-output-string out))))))))

(def (dsc-write-atomic-string! dst raw-str)
  (let ((tmp (string-append dst ".tmp")))
    (call-with-output-file tmp (lambda (p) (display raw-str p)))
    (when (file-exists? dst)
      (with-exception-catcher (lambda (_) #f) (lambda () (delete-file dst))))
    (rename-file tmp dst)
    (string-length raw-str)))

(def (dsc-decode-slot-status code)
  (case code
    ((0) 'valid) ((1) 'absent) ((2) 'corrupt) ((3) 'tampered)
    ((4) 'invalid-schema) ((5) 'tenant-mismatch)
    ((6) 'geometry-mismatch) ((7) 'expired) (else 'corrupt)))

(def (dsc-decode-origin code)
  (case code ((1) 'primary) ((2) 'previous) (else 'none)))

(def (dsc-decode-recovery-status code)
  (case code
    ((0) 'ok) ((1) 'tenant-denied) ((2) 'expired)
    ((3) 'geometry-mismatch) ((4) 'both-rejected)
    ((5) 'cursor-conflict) (else 'both-rejected)))

(def (dsc-decode-rotation-action code)
  (case code
    ((0) 'skip-absent) ((1) 'promote)
    ((2) 'skip-poisoned) (else 'reject-regress)))

(def (durable-streaming-checkpoint-caps)
  (c-kont-dsc-caps))

(def (emmu-has-durable-streaming-checkpoint?)
  (= (bitwise-and (durable-streaming-checkpoint-caps) +dsc-cap-all+)
     +dsc-cap-all+))

(def (compute-dsc-geometry-digest n-layers n-experts hidden-dim shared-ffn
                                  expert-ffn vocab-size top-k)
  (c-kont-dsc-geometry-digest
    (u32vector (%u32-safe n-layers) (%u32-safe n-experts)
               (%u32-safe hidden-dim) (%u32-safe shared-ffn)
               (%u32-safe expert-ffn) (%u32-safe vocab-size)
               (%u32-safe top-k))))

(def (compute-dsc-session-key-hash sid)
  (if (and (string? sid) (> (string-length sid) 0))
    (c-kont-dsc-session-key-hash (%str->ascii-u8 sid))
    0))

(def (dsc-record->params-u64 (rec : DurableCheckpointRecord))
  (u64vector
    (dsc-u64-safe (DurableCheckpointRecord-tenant-domain rec))
    (dsc-u64-safe (DurableCheckpointRecord-session-key-hash rec))
    (dsc-u64-safe (DurableCheckpointRecord-epoch-gen rec))
    (dsc-u64-safe (DurableCheckpointRecord-total-tokens rec))
    (dsc-u64-safe (DurableCheckpointRecord-committed-seq rec))
    (dsc-u64-safe (DurableCheckpointRecord-chunk-tokens rec))
    (dsc-u64-safe (DurableCheckpointRecord-slot-bytes rec))
    (dsc-u64-safe (DurableCheckpointRecord-created-ms rec))
    (dsc-u64-safe (DurableCheckpointRecord-ttl-ms rec))
    (if (DurableCheckpointRecord-quarantine-latched? rec) 1 0)
    (if (DurableCheckpointRecord-audit-exact? rec) 1 0)
    (dsc-u64-safe (DurableCheckpointRecord-geometry-digest rec))))

(def (seal-durable-checkpoint-record (rec : DurableCheckpointRecord))
  (let ((params (dsc-record->params-u64 rec))
        (seal   (make-u8vector 32 0)))
    (if (= (c-kont-dsc-seal-record params seal) 0)
      (values #t (%u8->hex seal))
      (values #f ""))))

(def (dsc-record->json-string (rec : DurableCheckpointRecord) geom-alist escape-alist)
  (json->string
    (hash ("format" +dsc-format-tag+)
          ("session_id" (DurableCheckpointRecord-session-id rec))
          ("tenant_domain" (DurableCheckpointRecord-tenant-domain rec))
          ("session_key_hash" (number->string (DurableCheckpointRecord-session-key-hash rec)))
          ("epoch_gen" (DurableCheckpointRecord-epoch-gen rec))
          ("total_tokens" (DurableCheckpointRecord-total-tokens rec))
          ("committed_seq" (DurableCheckpointRecord-committed-seq rec))
          ("chunk_tokens" (DurableCheckpointRecord-chunk-tokens rec))
          ("slot_bytes" (DurableCheckpointRecord-slot-bytes rec))
          ("created_ms" (DurableCheckpointRecord-created-ms rec))
          ("ttl_ms" (DurableCheckpointRecord-ttl-ms rec))
          ("quarantine_latched" (if (DurableCheckpointRecord-quarantine-latched? rec) #t #f))
          ("audit_exact" (if (DurableCheckpointRecord-audit-exact? rec) #t #f))
          ("geometry_digest" (number->string (DurableCheckpointRecord-geometry-digest rec)))
          ("seal_sha256" (DurableCheckpointRecord-seal-hex rec))
          ("n_layers" (cdr (assq 'n-layers geom-alist)))
          ("n_experts" (cdr (assq 'n-experts geom-alist)))
          ("hidden_dim" (cdr (assq 'hidden-dim geom-alist)))
          ("shared_ffn" (cdr (assq 'shffn geom-alist)))
          ("expert_ffn" (cdr (assq 'sffn geom-alist)))
          ("vocab_size" (cdr (assq 'vocab-size geom-alist)))
          ("top_k" (cdr (assq 'top-k geom-alist)))
          ("n_hot" (cdr (assq 'n-hot geom-alist)))
          ("cand_count" (cdr (assq 'cand-count geom-alist)))
          ("cand_elide" (cdr (assq 'cand-elide escape-alist)))
          ("cand_jf" (cdr (assq 'cand-jf escape-alist)))
          ("verified_ms" (if (cdr (assq 'verified-ms? escape-alist)) #t #f))
          ("delta_ready" (if (cdr (assq 'delta-ready? escape-alist)) #t #f)))))

(def (%parse-u64-field v)
  (cond ((dsc-exact-nonneg-int? v) v)
        ((string? v) (let ((n (string->number v))) (and (dsc-exact-nonneg-int? n) n)))
        (else #f)))

(def (dsc-parse-checkpoint-json raw)
  (let ((zero-p (make-u64vector 12 0))
        (zero-s (make-u8vector 32 0)))
    (if (not (and (string? raw) (> (string-length raw) 0)))
      (values #f zero-p zero-s #f #f #f)
      (let ((doc (with-exception-catcher
                   (lambda (_e) #f)
                   (lambda () (string->json raw %dsc-json-read-opts)))))
        (if (not (hash-table? doc))
          (values #f zero-p zero-s #f #f #f)
          (let* ((fmt (hash-get doc "format"))
                 (sid (hash-get doc "session_id"))
                 (ten (hash-get doc "tenant_domain"))
                 (skh (%parse-u64-field (hash-get doc "session_key_hash")))
                 (epg (%parse-u64-field (hash-get doc "epoch_gen")))
                 (tot (%parse-u64-field (hash-get doc "total_tokens")))
                 (cseq (%parse-u64-field (hash-get doc "committed_seq")))
                 (ctok (%parse-u64-field (hash-get doc "chunk_tokens")))
                 (sby (%parse-u64-field (hash-get doc "slot_bytes")))
                 (cms (%parse-u64-field (hash-get doc "created_ms")))
                 (tms (%parse-u64-field (hash-get doc "ttl_ms")))
                 (ql  (hash-get doc "quarantine_latched"))
                 (ae  (hash-get doc "audit_exact"))
                 (gd  (%parse-u64-field (hash-get doc "geometry_digest")))
                 (shex (hash-get doc "seal_sha256"))
                 (su8 (%hex->u8-32 shex))
                 (nl (hash-get doc "n_layers")) (ne (hash-get doc "n_experts"))
                 (hd (hash-get doc "hidden_dim")) (shf (hash-get doc "shared_ffn"))
                 (exf (hash-get doc "expert_ffn")) (vs (hash-get doc "vocab_size"))
                 (tk (hash-get doc "top_k")) (nh (hash-get doc "n_hot"))
                 (cc (hash-get doc "cand_count")) (ce (hash-get doc "cand_elide"))
                 (cj (hash-get doc "cand_jf")) (vm (hash-get doc "verified_ms"))
                 (dr (hash-get doc "delta_ready")))
            (if (and (equal? fmt +dsc-format-tag+)
                     (string? sid) (> (string-length sid) 0)
                     (dsc-exact-nonneg-int? ten) (<= ten 4294967295)
                     skh epg tot cseq ctok sby cms tms gd
                     (boolean? ql) (boolean? ae) su8
                     (dsc-exact-nonneg-int? nl) (dsc-exact-nonneg-int? ne)
                     (dsc-exact-nonneg-int? hd) (dsc-exact-nonneg-int? shf)
                     (dsc-exact-nonneg-int? exf) (dsc-exact-nonneg-int? vs)
                     (dsc-exact-nonneg-int? tk) (dsc-exact-nonneg-int? nh)
                     (dsc-exact-nonneg-int? cc) (dsc-exact-nonneg-int? ce)
                     (dsc-exact-nonneg-int? cj) (boolean? vm) (boolean? dr))
              (let* ((rec (make-DurableCheckpointRecord
                            sid ten skh epg tot cseq ctok sby cms tms
                            ql ae gd shex))
                     (geom `((n-layers . ,nl) (n-experts . ,ne) (hidden-dim . ,hd)
                             (shffn . ,shf) (sffn . ,exf) (vocab-size . ,vs)
                             (top-k . ,tk) (n-hot . ,nh) (cand-count . ,cc)))
                     (esc  `((cand-elide . ,ce) (cand-jf . ,cj)
                             (verified-ms? . ,vm) (delta-ready? . ,dr))))
                (values #t (dsc-record->params-u64 rec) su8 rec geom esc))
              (values #f zero-p zero-s #f #f #f))))))))
